import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/theme/veil_theme.dart';
import 'package:veil_mobile/src/features/device_transfer/data/device_transfer_controller.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_old_device_panel.dart';
import 'package:veil_mobile/src/features/device_transfer/presentation/device_transfer_step.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';
import 'package:veil_mobile/src/shared/presentation/veil_ui.dart';

import '../layout/support/phone_layout_probe.dart' show loadTestFonts;

// The old phone's half of a move, as Signal's: a start screen of three
// plain numbered lines and "Get code"; then the code with "Copy code", how
// long it holds, the new phone's code and "Approve". These are the states a
// screenshot run does not reach: a session that ran out, what an approval
// came to, and a failure.

final _en = lookupAppLocalizations(const Locale('en'));
final _now = DateTime(2026, 4, 2, 12);
const _code = 'VEIL_TRANSFER::session-1::token-1';

// What the screen shows of it: no prefix, which no one reads, and the
// session and the token on a line each.
const _shown = 'session-1::\ntoken-1';

// A code as the relay's ids make it: a session and a token, both UUIDs.
const _realCode =
    'VEIL_TRANSFER::8b6f0c1e-2d3a-4f5b-9c7d-1e2f3a4b5c6d::c47d2e19-8a3b-4f60-b915-2e7a0d6c3f84';
const _realShown = '8b6f0c1e-2d3a-4f5b-9c7d-1e2f3a4b5c6d::\nc47d2e19-8a3b-4f60-b915-2e7a0d6c3f84';

// [expiresAt] null is a device that has no session open.
Future<void> _pump(
  WidgetTester tester, {
  required TransferStatus? status,
  required DateTime? expiresAt,
  String? errorMessage,
  Size view = const Size(400, 3000),
  TextEditingController? claim,
  String code = _code,
}) {
  tester.view
    ..physicalSize = view
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(MaterialApp(
    theme: VeilTheme.dark(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: TransferOldDevicePanel(
          isBusy: false,
          transferSessionId: expiresAt == null ? null : 'session-1',
          transferCode: expiresAt == null ? null : code,
          status: status,
          transferExpiresAt: expiresAt,
          transferExpired: expiresAt != null && !expiresAt.isAfter(_now),
          errorMessage: errorMessage,
          claimIdController: claim ?? TextEditingController(),
          onIssue: () {},
          onApprove: () {},
          onCopyCode: () {},
          now: _now,
        ),
      ),
    ),
  ));
}

final _steps = [_en.deviceTransferOldStep1, _en.deviceTransferOldStep2, _en.deviceTransferOldStep3];

void main() {
  testWidgets('before a code: three plain numbered lines, then "Get code"', (tester) async {
    await _pump(tester, status: null, expiresAt: null);

    final issue = find.widgetWithText(FilledButton, _en.deviceTransferIssueToken);
    for (final (index, line) in _steps.indexed) {
      expect(find.text(line), findsOneWidget);
      expect(line, startsWith('${index + 1}. '));
      expect(tester.getRect(find.text(line)).bottom, lessThanOrEqualTo(tester.getRect(issue).top));
    }
    // Text, not a stepper: no check marks, no circles.
    expect(find.byIcon(Icons.check), findsNothing);
    expect(tester.widget<FilledButton>(issue).onPressed, isNotNull);
    expect(find.text(_en.deviceTransferOldIssueExpiredBody), findsNothing);
  });

  testWidgets('a session that ran out hides its code and asks for a new one on the start screen', (tester) async {
    await _pump(tester, status: const TransferTokenReady(), expiresAt: _now.subtract(const Duration(minutes: 1)));

    final issue = find.widgetWithText(FilledButton, _en.deviceTransferIssueToken);
    final expired = find.text(_en.deviceTransferOldIssueExpiredBody);
    expect(expired, findsOneWidget);
    expect(tester.getRect(expired).bottom, lessThanOrEqualTo(tester.getRect(issue).top));
    expect(tester.widget<FilledButton>(issue).onPressed, isNotNull);
    // A code nobody can use is not offered for copying, and nothing is
    // approved against it.
    expect(find.text(_shown), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text(_en.deviceTransferCopyPayload), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text(_en.deviceTransferApproveClaim), findsNothing);
  });

  testWidgets(
      'a live session: the code, the line never to share it, "Copy code", how long it holds, then the new phone\'s '
      'code and Approve', (tester) async {
    await _pump(tester, status: const TransferTokenReady(), expiresAt: _now.add(const Duration(minutes: 4)));

    final heading = find.text(_en.deviceTransferOldHandTitle);
    final code = find.text(_shown);
    // M2: the classic takeover asks for this code; the screen says not to.
    final neverShare = find.text(_en.deviceTransferOldNeverShare);
    final copy = find.widgetWithText(OutlinedButton, _en.deviceTransferCopyPayload);
    final expiry = find.text(_en.deviceTransferExpires(_en.deviceTransferExpiryInMinutes(4)));
    final field = find.byType(TextField);
    final approve = find.widgetWithText(FilledButton, _en.deviceTransferApproveClaim);
    for (final finder in [heading, code, neverShare, copy, expiry, field, approve]) {
      expect(finder, findsOneWidget);
    }
    expect(tester.widget<Text>(neverShare).style?.color, VeilPalette.dark.danger, reason: 'one danger line');
    expect(tester.getSize(copy).height, greaterThanOrEqualTo(44));
    // Top to bottom, in that order.
    final order = [heading, code, neverShare, copy, expiry, field, approve];
    for (var i = 1; i < order.length; i++) {
      expect(tester.getRect(order[i - 1]).bottom, lessThanOrEqualTo(tester.getRect(order[i]).top));
    }
    expect(tester.widget<TextField>(field).decoration!.labelText, _en.deviceTransferClaimInputLabel);
    expect(find.widgetWithText(FilledButton, _en.deviceTransferIssueToken), findsNothing);
    // The copied code's prefix is for the parser, not the reader.
    expect(find.textContaining('VEIL'), findsNothing);
    expect(find.text(_en.deviceTransferOldStep1), findsNothing, reason: 'the instructions were the start screen');
  });

  // A real code is longer than a phone is wide. Cut to one line that ended
  // in "…", it could be neither read off nor typed in on the new phone, only
  // copied; now it is all there, and a long press selects it.
  testWidgets('the whole code is shown, wrapping, selectable, in the body\'s type', (tester) async {
    await _pump(
      tester,
      status: const TransferTokenReady(),
      expiresAt: _now.add(const Duration(minutes: 4)),
      view: const Size(360, 3000),
      code: _realCode,
    );

    final shown = find.byKey(const ValueKey('transfer-code'));
    final code = tester.widget<SelectableText>(shown);
    expect(code.data, _realShown, reason: 'every character of it, the prefix aside');
    expect(code.maxLines, isNull);
    // It is selectable: its text is an editable's, read-only, which a long
    // press selects.
    final editable = tester.widget<EditableText>(find.descendant(of: shown, matching: find.byType(EditableText)));
    expect(editable.controller.text, _realShown);
    expect(editable.readOnly, isTrue);
    expect(editable.selectionEnabled, isTrue);
    // The body's own type: no monospace, no tracking.
    final bodyLarge = Theme.of(tester.element(shown)).textTheme.bodyLarge!;
    expect(editable.style.fontFamily, bodyLarge.fontFamily);
    expect(editable.style.fontFamily, isNot('monospace'));
    expect(editable.style.fontSize, bodyLarge.fontSize);
    expect(editable.style.letterSpacing ?? 0, lessThanOrEqualTo(0));
    // It wraps inside the screen rather than running off it or ending in "…".
    final rect = tester.getRect(shown);
    expect(rect.right, lessThanOrEqualTo(360));
    expect(rect.height, greaterThan(bodyLarge.fontSize! * 2), reason: 'two lines at least');
    // "Copy code" stays, under it.
    final copy = find.widgetWithText(OutlinedButton, _en.deviceTransferCopyPayload);
    expect(copy, findsOneWidget);
    expect(rect.bottom, lessThanOrEqualTo(tester.getRect(copy).top));
  });

  testWidgets('a long press selects the code', (tester) async {
    await _pump(
      tester,
      status: const TransferTokenReady(),
      expiresAt: _now.add(const Duration(minutes: 4)),
      view: const Size(360, 3000),
      code: _realCode,
    );
    final shown = find.byKey(const ValueKey('transfer-code'));
    await tester.longPress(shown);
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(find.descendant(of: shown, matching: find.byType(EditableText)));
    expect(editable.textEditingValue.selection.isCollapsed, isFalse, reason: 'a word of it is selected');
  });

  testWidgets('what an approval came to is said under the button that approves, in green', (tester) async {
    await _pump(
      tester,
      status: const TransferClaimApproved('claim-7', 'AB12 CD34'),
      expiresAt: _now.add(const Duration(minutes: 4)),
    );

    final approved = find.text(_en.deviceTransferStatusClaimApproved);
    expect(approved, findsOneWidget);
    final approve = find.widgetWithText(FilledButton, _en.deviceTransferApproveClaim);
    expect(tester.getRect(approve).bottom, lessThanOrEqualTo(tester.getRect(approved).top));
    final context = tester.element(approved);
    expect(tester.widget<Text>(approved).style?.color, context.veilPalette.success);
    expect(find.byType(VeilNotice), findsNothing, reason: 'good news is a line, not a notice');
    // This phone's part is done.
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
  });

  // A failure used to stand above the steps, a screenful away from the
  // button that was tapped.
  testWidgets('a failed approval is said under the button that approves', (tester) async {
    await _pump(
      tester,
      // An earlier answer of the relay, which the failure replaces.
      status: const TransferClaimNotWaiting('claim-7'),
      expiresAt: _now.add(const Duration(minutes: 4)),
      errorMessage: 'The relay did not answer.',
    );

    final failure = find.text('The relay did not answer.');
    expect(failure, findsOneWidget);
    // One line in the danger colour, not a box: there is nothing to decide.
    expect(find.byType(VeilNotice), findsNothing);
    expect(tester.widget<Text>(failure).style?.color, tester.element(failure).veilPalette.danger);
    final approve = find.widgetWithText(FilledButton, _en.deviceTransferApproveClaim);
    expect(tester.getRect(approve).bottom, lessThanOrEqualTo(tester.getRect(failure).top));
    expect(find.text(_en.deviceTransferStatusClaimNotWaiting('claim-7')), findsNothing,
        reason: 'the last thing that happened is the failure');
  });

  testWidgets('a claim waiting for approval puts no line under the button: the dialog shows it', (tester) async {
    await _pump(
      tester,
      status: const TransferClaimWaiting('claim-7', 'AB12 CD34'),
      expiresAt: _now.add(const Duration(minutes: 4)),
    );
    expect(find.byType(TransferStepResult), findsNothing);
    expect(find.textContaining('AB12'), findsNothing);
  });

  testWidgets('a failed approval comes into view on a phone, where the button is at the foot of the screen',
      (tester) async {
    // A phone with the keyboard up: less room than the screen holds.
    const phone = Size(360, 300);
    final open = _now.add(const Duration(minutes: 4));
    await _pump(tester, status: const TransferTokenReady(), expiresAt: open, view: phone);
    final approve = find.widgetWithText(FilledButton, _en.deviceTransferApproveClaim);
    // The user scrolled until the button was just on screen, and tapped it.
    await Scrollable.ensureVisible(tester.element(approve), alignment: 1);
    await tester.pump();
    expect(tester.getRect(approve).bottom, closeTo(phone.height, 1));

    await _pump(tester, status: const TransferTokenReady(), expiresAt: open, view: phone, errorMessage: 'No answer.');
    await tester.pump();
    await tester.pump();

    final failure = tester.getRect(find.byType(TransferStepResult));
    expect(failure.top, greaterThanOrEqualTo(0));
    expect(failure.bottom, lessThanOrEqualTo(phone.height));
    expect(find.text('No answer.'), findsOneWidget);
    // The button it is about is still on screen above it.
    expect(tester.getRect(approve).top, greaterThanOrEqualTo(0));
  });

  testWidgets('a failure to issue is said above the button that issues', (tester) async {
    await _pump(tester, status: null, expiresAt: null, errorMessage: 'The relay did not answer.');

    final failure = find.text('The relay did not answer.');
    expect(failure, findsOneWidget);
    expect(find.byType(VeilNotice), findsNothing, reason: 'a line, not a box');
    final issue = find.widgetWithText(FilledButton, _en.deviceTransferIssueToken);
    expect(tester.getRect(find.text(_en.deviceTransferOldStep3)).bottom, lessThanOrEqualTo(tester.getRect(failure).top));
    expect(tester.getRect(failure).bottom, lessThanOrEqualTo(tester.getRect(issue).top));
    expect(tester.widget<FilledButton>(issue).onPressed, isNotNull, reason: 'issuing can be tried again');
  });

  testWidgets('a build with no relay says so above the button, and does not offer to issue', (tester) async {
    await _pump(tester, status: const TransferNeedsApi(), expiresAt: null);

    final issue = find.widgetWithText(FilledButton, _en.deviceTransferIssueToken);
    final needsApi = find.text(_en.deviceTransferStatusNeedsApi);
    expect(needsApi, findsOneWidget);
    expect(tester.getRect(needsApi).bottom, lessThanOrEqualTo(tester.getRect(issue).top));
    expect(tester.widget<FilledButton>(issue).onPressed, isNull);
  });

  group('the approve dialog', () {
    Future<Future<bool>> open(WidgetTester tester) async {
      late Future<bool> result;
      await tester.pumpWidget(MaterialApp(
        theme: VeilTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => result = confirmTransferApproval(context, fingerprint: 'AB12 CD34'),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return result;
    }

    // M2: someone posing as support or family gets the code and asks the
    // user to approve a phone the user has never seen.
    testWidgets('asks first whether the new phone is in your hand; No approves nothing', (tester) async {
      final result = await open(tester);
      expect(find.text(_en.deviceTransferInHandTitle), findsOneWidget, reason: 'Approve went straight to the move');
      expect(find.text(_en.deviceTransferInHandBody), findsOneWidget);
      expect(find.text(_en.deviceTransferApproveTitle), findsNothing);
      await tester.tap(find.byKey(const ValueKey('transfer-in-hand-no')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing, reason: 'No leads nowhere');
      expect(await result, isFalse);
    });

    testWidgets('names the key fingerprint the new phone shows and what moving does, before anything is signed',
        (tester) async {
      final result = await open(tester);
      await tester.tap(find.byKey(const ValueKey('transfer-in-hand-yes')));
      await tester.pumpAndSettle();
      expect(find.text(_en.deviceTransferApproveTitle), findsOneWidget);
      expect(find.text(_en.deviceTransferApproveBody('AB12 CD34')), findsOneWidget);
      await tester.tap(find.text(_en.commonCancel));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    });

    // A dialog takes taps from its first frame, and the next one can open
    // with its yes where the last one's was: neither yes takes a tap until
    // its dialog has opened and a moment more.
    testWidgets('a double tap on Yes, or on the button that asked, moves nothing', (tester) async {
      final result = await open(tester);
      var settled = false;
      unawaited(result.then((_) => settled = true));
      final yes = tester.getCenter(find.byKey(const ValueKey('transfer-in-hand-yes')));
      await tester.tapAt(yes);
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text(_en.deviceTransferApproveTitle), findsOneWidget);
      final move = find.byKey(const ValueKey('transfer-approve-confirm'));
      expect(tester.widget<TextButton>(move).onPressed, isNull, reason: 'Move account took taps while it opened');
      await tester.tapAt(yes);
      await tester.tapAt(tester.getCenter(move));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tapAt(tester.getCenter(move));
      await tester.pump();
      expect(find.text(_en.deviceTransferApproveTitle), findsOneWidget);
      expect(settled, isFalse, reason: 'taps while the dialog opened decided the move');

      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.commonCancel));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    });

    testWidgets('"Move account" is the only way to approve', (tester) async {
      final result = await open(tester);
      await tester.tap(find.byKey(const ValueKey('transfer-in-hand-yes')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.deviceTransferApproveAction));
      await tester.pumpAndSettle();
      expect(await result, isTrue);
    });
  });

  // Wrapped wherever the line ran out, the code broke inside an id
  // ("…4b5c6d::c4" over "7d2e19-…" at 360), which someone typing it off
  // could not tell from the code. Real glyphs, so widths are a phone's.
  group('on a phone', () {
    setUpAll(loadTestFonts);

    for (final width in [360.0, 390.0]) {
      testWidgets('at $width the session and the token are a line each, neither broken', (tester) async {
        await _pump(
          tester,
          status: const TransferTokenReady(),
          expiresAt: _now.add(const Duration(minutes: 4)),
          view: Size(width, 3000),
          code: _realCode,
        );
        final shown = find.byKey(const ValueKey('transfer-code'));
        final editable = tester.state<EditableTextState>(find.descendant(of: shown, matching: find.byType(EditableText)));
        final text = editable.textEditingValue.text;
        String lineAt(int offset) {
          final line = editable.renderEditable.getLineAtOffset(TextPosition(offset: offset));
          return text.substring(line.start, line.end).trimRight();
        }

        const session = '8b6f0c1e-2d3a-4f5b-9c7d-1e2f3a4b5c6d';
        const token = 'c47d2e19-8a3b-4f60-b915-2e7a0d6c3f84';
        expect(lineAt(0), '$session::', reason: 'the first line is the session, whole');
        expect(lineAt(text.length - 1), token, reason: 'the second line is the token, whole');
        expect(tester.getRect(shown).right, lessThanOrEqualTo(width));
      });
    }
  });
}
