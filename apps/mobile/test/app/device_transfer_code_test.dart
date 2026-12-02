import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/theme/veil_theme.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_code.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_new_device_panel.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';

import '../layout/support/phone_layout_probe.dart' show loadTestFonts;

// The codes a move passes between two phones, as the user sees and types
// them.

// The relay's claim id is randomUUID(): 36 characters.
const _claimId = '3f2b9c7e-5a14-4d0b-9e2f-8c61a7d4b250';

void main() {
  group('transfer code', () {
    test('is shown without the prefix the copied code starts with, the session and the token on a line each', () {
      expect(transferCodeForDisplay('VEIL_TRANSFER::session-1::token-1'), 'session-1::\ntoken-1');
      expect(transferCodeForDisplay('session-1::token-1'), 'session-1::\ntoken-1');
    });

    test('is read as copied, as shown, as typed off it, or as two labelled lines', () {
      for (final raw in [
        'VEIL_TRANSFER::session-1::token-1',
        'session-1::token-1',
        transferCodeForDisplay('VEIL_TRANSFER::session-1::token-1'),
        // Typed off the screen with a space or a break where its line ends.
        'session-1:: token-1',
        'session-1 ::\ntoken-1 ',
        ' sess ion-1::tok en-1',
        'session session-1\ntoken token-1',
      ]) {
        final parsed = parseTransferCode(raw);
        expect(parsed, isNotNull, reason: raw);
        expect(parsed!.sessionId, 'session-1', reason: raw);
        expect(parsed.transferToken, 'token-1', reason: raw);
      }
    });

    test('anything else is not a code', () {
      for (final raw in [
        '',
        'session-1',
        'VEIL_TRANSFER::session-1',
        'VEIL_TRANSFER::session-1::',
        '::token-1',
        'a::b::c',
        'session-1:token-1',
        ' ::token-1',
      ]) {
        expect(parseTransferCode(raw), isNull, reason: raw);
      }
    });
  });

  // RX3: the composer refuses a draft that holds the code, in either form.
  group('a move code in a message', () {
    const session = '8b6f0c1e-2d3a-4f5b-9c7d-1e2f3a4b5c6d';
    const token = 'c47d2e19-8a3b-4f60-b915-2e7a0d6c3f84';

    test('is found as copied, as shown, or typed off with spaces and breaks', () {
      for (final text in [
        'VEIL_TRANSFER::$session::$token',
        'my code is VEIL_TRANSFER::$session::$token thanks',
        'veil_transfer::anything',
        transferCodeForDisplay('VEIL_TRANSFER::$session::$token'),
        'code: $session ::\n$token',
        '${session.toUpperCase()}::${token.toUpperCase()}',
        '8b6f0c1e-2d3a-4f5b- 9c7d-1e2f3a4b5c6d::c47d2e19-8a3b-4f60-b915-2e7a0d6c3f84',
        // Read out or typed off it, the "::" is often dropped.
        '$session $token',
        '$session\n$token',
        'the code is $session and $token',
      ]) {
        expect(containsTransferCode(text), isTrue, reason: text);
      }
    });

    test('everyday text, one id, or a safety code is not one', () {
      for (final text in [
        'see you at 6',
        'what is the code for the door',
        'send me the code it shows',
        'session $session',
        _claimId,
        'C++::std::string',
        'ratio 10::20',
        '$session, then a long while later, $token',
      ]) {
        expect(containsTransferCode(text), isFalse, reason: text);
      }
    });

    // The two lines sent in two messages: either id of the code this phone
    // has open is a code on its own.
    test('either id of the open code is one on its own', () {
      for (final text in [
        'session $session',
        'it says ${token.toUpperCase()}',
        '${session.substring(0, 18)} ${session.substring(18)}'
      ]) {
        expect(containsTransferCode(text, openParts: [session, token]), isTrue, reason: text);
        expect(containsTransferCode(text), isFalse, reason: '$text with no code open');
      }
      // No code open, or one too short to be an id, matches nothing.
      expect(containsTransferCode('see you at 6', openParts: [null, null]), isFalse);
      expect(containsTransferCode('see you at 6', openParts: ['6', 'you']), isFalse);
    });
  });

  group('TransferClaimCode', () {
    // Real glyphs (the probe's Roboto under `monospace`), not the test
    // font's squares, so widths are near a phone's.
    setUpAll(loadTestFonts);

    Future<void> pump(WidgetTester tester, Size size, {required bool light, double textScale = 1}) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: light ? VeilTheme.light() : VeilTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
          child: const Scaffold(
            body: Padding(
              padding: EdgeInsets.symmetric(horizontal: VeilSpace.md),
              child: Center(child: TransferClaimCode(_claimId)),
            ),
          ),
        ),
      ));
    }

    test('is cut only after a hyphen', () {
      expect(TransferClaimCode.groupsOf(_claimId), ['3f2b9c7e-', '5a14-', '4d0b-', '9e2f-', '8c61a7d4b250']);
      expect(TransferClaimCode.groupsOf(_claimId).join(), _claimId);
      expect(TransferClaimCode.groupsOf('claim-7'), ['claim-', '7']);
      expect(TransferClaimCode.groupsOf('abc'), ['abc']);
    });

    // A display style outside the scale (36sp) with letter spacing wrapped
    // the code over three lines, breaking "4d0b" in the middle.
    for (final (size, light, scale) in [
      (const Size(360, 640), false, 1.0),
      (const Size(390, 844), true, 1.0),
      (const Size(360, 640), false, 1.3),
    ]) {
      testWidgets(
          'at ${size.width.toInt()}x${size.height.toInt()} ${light ? 'light' : 'dark'}, text x$scale: '
          'a scale style in monospace with no tracking, no group split, inside the screen', (tester) async {
        await pump(tester, size, light: light, textScale: scale);
        final context = tester.element(find.byType(TransferClaimCode));
        final headline = Theme.of(context).textTheme.headlineMedium!;
        final groups = find.descendant(of: find.byType(TransferClaimCode), matching: find.byType(Text));
        expect(groups, findsNWidgets(5));
        final lineHeight = headline.fontSize! * headline.height! * scale;
        for (final element in groups.evaluate()) {
          final text = element.widget as Text;
          expect(text.style!.fontSize, headline.fontSize);
          expect(text.style!.fontFamily, 'monospace');
          expect(text.style!.letterSpacing, 0);
          final rect = tester.getRect(find.byWidget(text));
          expect(rect.height, lessThan(lineHeight * 1.5), reason: '"${text.data}" wraps inside itself');
          expect(rect.left, greaterThanOrEqualTo(VeilSpace.md - 0.5));
          expect(rect.right, lessThanOrEqualTo(size.width - VeilSpace.md + 0.5));
        }
        // Read whole by a screen reader.
        final handle = tester.ensureSemantics();
        expect(find.bySemanticsLabel(_claimId), findsOneWidget);
        handle.dispose();
      });
    }
  });
}
