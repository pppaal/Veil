import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/util/base64url.dart';
import 'package:veil_mobile/src/features/safety/presentation/opening_hold.dart';
import 'package:veil_mobile/src/features/safety/presentation/verify_confirm.dart';
import 'package:veil_mobile/src/features/security/domain/safety_numbers.dart';
import 'package:veil_mobile/src/features/security/presentation/safety_numbers_screen.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';

import '../layout/support/trust_seed.dart';
import 'phone_app.dart';

// Verifying Sam, whom alex saved and talks to a lot but never compared
// numbers with, on a 360x640 phone. For a contact like Sam the dialog is
// the plain one: no box, so its Mark as verified is the second tap. At this
// size it sits right where the page's Mark as verified was, and a dialog
// takes taps from its first frame: a double tap, as an older parent often
// makes, verified Sam without the dialog being read. Its Mark as verified
// now waits until the dialog has opened and a moment more.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LayoutIdentities identities;
  final en = lookupAppLocalizations(const Locale('en'));
  const sam = 'Sam Rivera';
  const location = '/safety-numbers/$chatConversationId';
  const nudge = ChatAttention(trust: TrustCase.nudge);

  setUpAll(() async {
    await loadBundledFonts();
    identities = await LayoutIdentities.generate();
  });

  final dialog = find.byType(SafetyVerifyConfirmDialog);
  final confirm = find.byKey(SafetyVerifyConfirmDialog.confirmKey);
  Finder pageButton() => find
      .ancestor(
          of: find.text(en.safetyNumbersMarkVerified), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))
      .first;

  // The safety number is derived on a background isolate, which only real
  // time moves forward.
  Future<void> awaitNumber(WidgetTester tester) async {
    final loading = find.byKey(SafetyNumbersScreen.loadingKey);
    for (var i = 0; i < 250 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await pumpFrames(tester, frames: 3);
  }

  Future<bool> samVerified(LayoutWorld world) =>
      world.messenger.isUserVerified(world.relay.partiesByHandle[peerHandle]!.userId);

  // Two taps at [at], [gap] apart: a double tap.
  Future<void> doubleTap(WidgetTester tester, Offset at, {Duration gap = const Duration(milliseconds: 120)}) async {
    await tester.tapAt(at);
    await tester.pump(gap);
    await tester.tapAt(at);
    await pumpFrames(tester, frames: 6);
  }

  Future<void> cancelIfOpen(WidgetTester tester) async {
    if (dialog.evaluate().isEmpty) return;
    await tester.tap(find.text(en.safetyNumbersCancel));
    await pumpFrames(tester, frames: 4);
  }

  testWidgets('a saved contact gets the plain dialog: no box, and Mark as verified is the second tap', (tester) async {
    await withPhoneApp(tester, identities, location: location, attention: nudge, body: (world) async {
      await awaitNumber(tester);
      await tester.tap(find.text(en.safetyNumbersMarkVerified));
      await pumpFrames(tester, frames: 6);
      expect(dialog, findsOneWidget);
      expect(find.text(en.safetyVerifyConfirmBody(sam)), findsOneWidget);
      expect(find.text(en.safetyVerifyCareful), findsNothing, reason: 'Sam is saved and known: the plain dialog');
      expect(find.byKey(SafetyVerifyConfirmDialog.affirmKey), findsNothing);
      expect(await samVerified(world), isFalse);

      await tester.tap(confirm);
      await pumpFrames(tester, frames: 4);
      expect(dialog, findsNothing);
      expect(await samVerified(world), isTrue);
    });
  });

  testWidgets('a double tap on Mark as verified at 360x640 verifies no one', (tester) async {
    await withPhoneApp(tester, identities, location: location, attention: nudge, body: (world) async {
      await awaitNumber(tester);
      final page = tester.getRect(pageButton());

      // Where the dialog's Mark as verified sits: over the page's.
      await tester.tap(find.text(en.safetyNumbersMarkVerified));
      await pumpFrames(tester, frames: 6);
      final yes = tester.getRect(confirm);
      await cancelIfOpen(tester);
      expect(page.overlaps(yes), isTrue, reason: 'at 360x640 the second tap of a double tap lands on the yes');

      for (final x in [0.5, 0.75, 0.85]) {
        await doubleTap(tester, Offset(page.left + page.width * x, page.center.dy));
        expect(await samVerified(world), isFalse, reason: 'a double tap at ${x * 100}% verified Sam');
        await cancelIfOpen(tester);
      }
      for (final gap in [100, 150, 300]) {
        await doubleTap(tester, yes.center, gap: Duration(milliseconds: gap));
        expect(await samVerified(world), isFalse, reason: 'two taps ${gap}ms apart verified Sam');
        await cancelIfOpen(tester);
      }
    });
  });

  testWidgets('the dialog\'s Mark as verified is off while it opens and a moment after', (tester) async {
    await withPhoneApp(tester, identities, location: location, attention: nudge, body: (world) async {
      await awaitNumber(tester);
      await tester.tap(find.text(en.safetyNumbersMarkVerified));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(dialog, findsOneWidget);
      expect(tester.widget<TextButton>(confirm).onPressed, isNull, reason: 'on while the dialog opens');
      await tester.tap(confirm, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<TextButton>(confirm).onPressed, isNull, reason: 'on as soon as the dialog has opened');
      expect(await samVerified(world), isFalse);

      // On once the hold is over, in frames as a phone draws them.
      for (var waited = Duration.zero; waited <= OpeningHold.hold; waited += const Duration(milliseconds: 50)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump();
      expect(tester.widget<TextButton>(confirm).onPressed, isNotNull);
      await tester.tap(confirm);
      await pumpFrames(tester, frames: 4);
      expect(await samVerified(world), isTrue);
    });
  });

  // A matching pasted code opens the same dialog: Compare, tapped twice,
  // verifies no one either.
  testWidgets('a double tap on Compare with Sam\'s code verifies no one', (tester) async {
    await withPhoneApp(tester, identities, location: location, attention: nudge, body: (world) async {
      final theirs = encodeSafetyQrPayload(
        localUserId: world.relay.partiesByHandle[peerHandle]!.userId,
        localIdentityKey: base64UrlNoPadDecode(identities.peer.identityPublicKey),
        remoteUserId: world.relay.partiesByHandle[selfHandle]!.userId,
        remoteIdentityKey: base64UrlNoPadDecode(identities.self.identityPublicKey),
      );
      await awaitNumber(tester);
      final paste = find.text(en.safetyNumbersScanAction);
      await tester.dragUntilVisible(paste, find.byType(Scrollable).last, const Offset(0, -200));
      await pumpFrames(tester, frames: 2);
      await tester.tap(paste);
      await pumpFrames(tester, frames: 6);
      await tester.enterText(find.byType(TextField), theirs);
      await pumpFrames(tester, frames: 2);
      await doubleTap(tester, tester.getCenter(find.widgetWithText(TextButton, en.safetyNumbersScanVerify)));
      expect(dialog, findsOneWidget, reason: 'Sam\'s code did not match');
      expect(await samVerified(world), isFalse, reason: 'the second tap on Compare verified Sam');
      await cancelIfOpen(tester);
      expect(await samVerified(world), isFalse);
    });
  });
}
