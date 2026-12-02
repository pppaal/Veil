import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/app/app_state.dart';
import 'package:veil_mobile/src/core/crypto/crypto_engine.dart';
import 'package:veil_mobile/src/core/crypto/lib_crypto_adapter.dart';
import 'package:veil_mobile/src/core/identity/identity_key_value_backend.dart';
import 'package:veil_mobile/src/core/identity/trusted_identity_resolver.dart';
import 'package:veil_mobile/src/core/identity/trusted_identity_store.dart';
import 'package:veil_mobile/src/core/storage/secure_storage_service.dart';
import 'package:veil_mobile/src/core/theme/veil_theme.dart';
import 'package:veil_mobile/src/core/util/base64url.dart';
import 'package:veil_mobile/src/features/conversations/data/messenger/identity_trust.dart';
import 'package:veil_mobile/src/features/conversations/data/veil_messenger_controller.dart';
import 'package:veil_mobile/src/features/security/presentation/safety_number_cards.dart';
import 'package:veil_mobile/src/features/safety/presentation/verify_confirm.dart';
import 'package:veil_mobile/src/features/security/domain/safety_numbers.dart';
import 'package:veil_mobile/src/features/security/presentation/safety_numbers_screen.dart';
import 'package:veil_mobile/src/l10n/generated/app_localizations.dart';

import '../support/async_wait.dart';
import '../support/fake_relay.dart';
import '../support/memory_secure_store.dart';
import '../support/mock_relay_parties.dart';
import '../support/strict_mock_crypto_adapter.dart';

const conv = 'conv-1';

/// The one number when no change is pending: its digits on the page.
final _number = find.byType(SafetyNumberCard);

/// Any words inside the number's block: there are none while it is the only
/// number on screen (the bar says what the page is).
final _labelOverNumber = find.descendant(of: _number, matching: find.textContaining(RegExp('[a-z]')));

/// A signed-in atlas, as the screen reads the session.
class _SignedIn extends AppSessionController {
  _SignedIn(SecureStorageService storage, FakeRelay relay, CryptoAdapter adapter)
      : super(storage, relay.clientFor('atlas'), adapter) {
    state = mockPartySession('atlas');
  }
}

/// Atlas looking at selene's safety number. Selene's device is pinned under
/// one real identity key while the directory serves another.
class _Fixture {
  late final IdentityTrust trust;
  late final SecureStorageService storage;
  late final LibCryptoAdapter adapter;
  late final FakeRelay relay;
  late final String pinnedKey;
  late final String servedKey;
  late final String localKey;
  late final VeilMessengerController controller;

  Future<void> setUp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.runAsync(() async {
      adapter = LibCryptoAdapter();
      relay = FakeRelay();
      seedMockParties(relay, conv, ['atlas', 'selene']);
      // Real identities: safety numbers take 32-byte keys.
      final local = await adapter.identity.generateDeviceIdentity('dev-atlas');
      localKey = local.identityPublicKey;
      pinnedKey = (await LibCryptoAdapter().identity.generateDeviceIdentity('dev-selene')).identityPublicKey;
      servedKey = (await LibCryptoAdapter().identity.generateDeviceIdentity('dev-selene')).identityPublicKey;
      storage = SecureStorageService(MemorySecureStore());
      await storage.persistDeviceSecretRefs(
        identityPrivateRef: local.identityPrivateKeyRef,
        authPrivateKey: 'auth',
        authPublicKey: 'auth-pub',
      );
      trust = IdentityTrust(TrustedIdentityResolver(store: TrustedIdentityStore(InMemoryIdentityKeyValueBackend())));
      await trust.resolver.evaluate('user-selene', 'dev-selene', pinnedKey);
      relay.bundleOverrides['selene'] = {
        ...relay.partiesByHandle['selene']!.bundleJson,
        'identityPublicKey': servedKey,
      };
    });
    // Disposed by the provider that owns it. Its engine opens a session from
    // a peer's first frame, as protocol v2 does.
    controller = mockPartyController(
      relay,
      'atlas',
      identityTrust: trust,
      adapter: StrictMockCryptoAdapter(localDeviceId: 'dev-atlas', opensSessionOnDecrypt: true),
    );
    await tester.runAsync(() => controller.applySession(mockPartySession('atlas')));
  }

  Future<void> pumpScreen(WidgetTester tester, {required Finder until, String conversationId = conv}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        messengerControllerProvider.overrideWith((ref) => controller),
        identityTrustProvider.overrideWithValue(trust),
        secureStorageProvider.overrideWithValue(storage),
        cryptoAdapterProvider.overrideWithValue(adapter),
        appSessionProvider.overrideWith((ref) => _SignedIn(storage, relay, adapter)),
      ],
      child: MaterialApp(
        theme: VeilTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SafetyNumbersScreen(conversationId: conversationId),
      ),
    ));
    await settleUntil(tester, () => until.evaluate().isNotEmpty);
  }

  // Safety numbers are derived on a background isolate and approvals touch
  // the keystore, so let real time pass between frames.
  Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
  }
}

void main() {
  testWidgets('directory key differing from pin shows warning', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);

    await fixture.pumpScreen(tester, until: _number);

    expect(find.text('The server lists a different key'), findsOneWidget);
    expect(_number, findsOneWidget);
    expect(_labelOverNumber, findsNothing);
    expect(find.text('Not verified'), findsOneWidget);
  });

  // The mark says what the chat's says: the key this device encrypts to was
  // compared. The directory serving another one is a warning under it, not
  // a second, contradicting answer beside the "Verified {date}" line.
  testWidgets('a verified contact stays verified while the directory serves another key, under the warning',
      (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    await tester.runAsync(() => fixture.trust.markVerified('user-selene', 'dev-selene', fixture.pinnedKey));

    await fixture.pumpScreen(tester, until: _number);

    expect(find.text('The server lists a different key'), findsOneWidget);
    expect(await tester.runAsync(() => fixture.controller.isUserVerified('user-selene')), isTrue);
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('Not verified'), findsNothing);
    expect(find.textContaining(RegExp(r'^Verified \w')), findsOneWidget, reason: 'Verified Nov 16, 2026');
    expect(find.text('Mark as verified'), findsNothing);
    final mark = tester.getRect(find.text('Verified'));
    final warning = tester.getRect(find.text('The server lists a different key'));
    expect(mark.bottom, lessThanOrEqualTo(warning.top));
  });

  testWidgets('a direct conversation shows the device its session encrypts to', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    await tester.runAsync(() async {
      // The directory serves selene's pinned device as pinned, but a device
      // of hers the directory does not list opened this conversation's
      // session, so replies are encrypted to that one.
      fixture.relay.bundleOverrides['selene'] = {
        ...fixture.relay.partiesByHandle['selene']!.bundleJson,
        'identityPublicKey': fixture.pinnedKey,
      };
      final otherKey = (await LibCryptoAdapter().identity.generateDeviceIdentity('dev-other')).identityPublicKey;
      await resolver.approve('user-selene', 'dev-other', otherKey);
      final mock = StrictMockCryptoAdapter();
      final sealed = await mock.messaging.encryptMessage(
        conversationId: conv,
        senderDeviceId: 'dev-other',
        recipientUserId: 'user-atlas',
        body: 'hello',
        messageKind: MessageKind.text,
        recipientBundle: relayBundle(fixture.relay, 'atlas'),
      );
      fixture.relay
          .inject(senderHandle: 'selene', conversationId: conv, envelope: mock.envelopeCodec.encodeApiEnvelope(sealed));
      await fixture.controller.loadConversationMessages(conv);
      await waitFor(() => fixture.controller.conversationById(conv)!.sessionState?.remoteDeviceId == 'dev-other');
    });

    await fixture.pumpScreen(tester, until: find.text('Mark as verified'));
    expect(find.text('The server lists another device'), findsOneWidget);
    expect(find.text('The server lists a different key'), findsNothing);

    // What the user compares, and verifies, is the device replies go to.
    await _markVerifiedThroughDialog(tester, fixture);
    final shown = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-other')))!;
    final served = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(shown.isVerified, isTrue);
    expect(served.isVerified, isFalse);
  });

  // M1: everything the scam checks do rests on "verified", so one tap, or a
  // code the other side sends, never verifies anyone on its own.
  testWidgets('one tap on Mark as verified only asks; Cancel and an unticked box verify no one', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    await fixture.pumpScreen(tester, until: find.text('Mark as verified'));

    await tester.tap(find.text('Mark as verified'));
    await tester.pumpAndSettle();
    expect(find.byType(SafetyVerifyConfirmDialog), findsOneWidget, reason: 'the tap verified with no question');
    expect((await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!.isVerified, isFalse);
    // Selene is new to atlas: the dialog says a sent code proves nothing,
    // and its Mark as verified is off until the box is ticked.
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.text(en.safetyVerifyCareful), findsOneWidget);
    final confirm = find.byKey(SafetyVerifyConfirmDialog.confirmKey);
    expect(tester.widget<TextButton>(confirm).onPressed, isNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byType(SafetyVerifyConfirmDialog), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(SafetyVerifyConfirmDialog), findsNothing);
    expect(find.text('Not verified'), findsOneWidget);
    expect((await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!.isVerified, isFalse);
  });

  testWidgets('a pasted code that matches asks before it verifies', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    // What selene's "Copy my code" gives, as a scammer would send their own.
    final theirs = encodeSafetyQrPayload(
      localUserId: 'user-selene',
      localIdentityKey: base64UrlNoPadDecode(fixture.pinnedKey),
      remoteUserId: 'user-atlas',
      remoteIdentityKey: base64UrlNoPadDecode(fixture.localKey),
    );
    await fixture.pumpScreen(tester, until: find.text('Paste their code'));

    Future<void> paste() async {
      await tester.tap(find.text('Paste their code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), theirs);
      await tester.tap(find.widgetWithText(TextButton, 'Compare'));
      await tester.pumpAndSettle();
    }

    await paste();
    expect(find.byType(SafetyVerifyConfirmDialog), findsOneWidget, reason: 'a matching paste verified at once');
    expect((await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!.isVerified, isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!.isVerified, isFalse);

    // Only the ticked box and Mark as verified verify.
    await paste();
    await tester.tap(find.byKey(SafetyVerifyConfirmDialog.affirmKey));
    await tester.pump();
    await tester.tap(find.byKey(SafetyVerifyConfirmDialog.confirmKey));
    await fixture.settleUntil(tester, () => find.text('Mark as verified').evaluate().isEmpty);
    expect((await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!.isVerified, isTrue);
  });

  testWidgets('verified contact key change is never accepted with one tap', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    await tester.runAsync(() async {
      await resolver.markVerified('user-selene', 'dev-selene', fixture.pinnedKey);
      expect(await fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey), isFalse);
    });
    expect(fixture.controller.pendingIdentityChangeFor(conv)!.requiresReverification, isTrue);

    final reverify = find.text('Verify the new number');
    await fixture.pumpScreen(tester, until: reverify);
    expect(find.text('Accept new number'), findsNothing);

    // The tap only opens the comparison; nothing is accepted yet.
    await tester.tap(reverify);
    await tester.pumpAndSettle();
    expect(find.text('Verify the new number?'), findsOneWidget);
    final accept = find.widgetWithText(TextButton, 'Verify');
    expect(tester.widget<TextButton>(accept).onPressed, isNull);
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(fixture.controller.pendingIdentityChangeFor(conv), isNotNull);

    // Cancelling keeps the old verified pin and the block.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Verify the new number?'), findsNothing);
    final kept = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(kept.identityKey, fixture.pinnedKey);
    expect(kept.isVerified, isTrue);
    expect(fixture.controller.pendingIdentityChangeFor(conv), isNotNull);

    // Only an explicit affirmation of the comparison accepts the new key.
    await tester.tap(reverify);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(accept);
    await tester.pump();
    await fixture.settleUntil(tester, () => fixture.controller.pendingIdentityChangeFor(conv) == null);

    final accepted = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(accepted.identityKey, fixture.servedKey);
    expect(accepted.isVerified, isTrue);
  });

  // A changed number is where whoever took the account asks to be verified
  // again, and their own code matches the new key: the paste asks with the
  // careful text and needs the box before it accepts the change.
  testWidgets('a pasted code that matches a changed number asks carefully before it accepts the change',
      (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    await tester.runAsync(() async {
      await resolver.markVerified('user-selene', 'dev-selene', fixture.pinnedKey);
      await fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey);
    });
    expect(fixture.controller.pendingIdentityChangeFor(conv)!.requiresReverification, isTrue);
    // What the new key's "Copy my code" gives.
    final theirs = encodeSafetyQrPayload(
      localUserId: 'user-selene',
      localIdentityKey: base64UrlNoPadDecode(fixture.servedKey),
      remoteUserId: 'user-atlas',
      remoteIdentityKey: base64UrlNoPadDecode(fixture.localKey),
    );
    await fixture.pumpScreen(tester, until: find.text('Paste their code'));

    await tester.tap(find.text('Paste their code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), theirs);
    await tester.tap(find.widgetWithText(TextButton, 'Compare'));
    await tester.pumpAndSettle();
    expect(find.byType(SafetyVerifyConfirmDialog), findsOneWidget, reason: 'a matching paste accepted the change');
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.text(en.safetyVerifyCareful), findsOneWidget);
    final confirm = find.byKey(SafetyVerifyConfirmDialog.confirmKey);
    expect(tester.widget<TextButton>(confirm).onPressed, isNull, reason: 'the box is not ticked');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(fixture.controller.pendingIdentityChangeFor(conv), isNotNull);
    final kept = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(kept.identityKey, fixture.pinnedKey);

    await tester.tap(find.byKey(SafetyVerifyConfirmDialog.affirmKey));
    await tester.pump();
    await tester.tap(confirm);
    await tester.pump();
    await fixture.settleUntil(tester, () => fixture.controller.pendingIdentityChangeFor(conv) == null);
    final accepted = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(accepted.identityKey, fixture.servedKey);
    expect(accepted.isVerified, isTrue);
  });

  testWidgets('a change replaced during the comparison is not accepted', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    late String relayKey;
    await tester.runAsync(() async {
      relayKey = (await LibCryptoAdapter().identity.generateDeviceIdentity('dev-selene')).identityPublicKey;
      await resolver.markVerified('user-selene', 'dev-selene', fixture.pinnedKey);
      await fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey);
    });

    final reverify = find.text('Verify the new number');
    await fixture.pumpScreen(tester, until: reverify);
    await tester.tap(reverify);
    await tester.pumpAndSettle();

    // The user compares the number on screen; meanwhile the relay delivers a
    // handshake from a key it controls, which replaces the pending change.
    await tester.runAsync(() => fixture.trust.admit(conv, 'user-selene', 'dev-selene', relayKey));
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Verify'));
    await fixture.settleUntil(
      tester,
      () => find.textContaining('It changed again while you were looking').evaluate().isNotEmpty,
    );

    expect(find.textContaining('It changed again while you were looking'), findsOneWidget);
    final kept = (await tester.runAsync(() => resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(kept.identityKey, fixture.pinnedKey);
    expect(kept.isVerified, isTrue);
    expect(fixture.controller.pendingIdentityChangeFor(conv)!.presentedKey, relayKey);
  });

  testWidgets('a group member counts as verified only when every device of theirs is', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    final resolver = fixture.trust.resolver;
    await tester.runAsync(() async {
      fixture.relay.addGroup('grp', ['atlas', 'selene']);
      await fixture.controller.refreshConversations();
      // Selene's compared device is verified; another of hers, admitted
      // before, never was, and may hold the group's chain keys.
      await resolver.markVerified('user-selene', 'dev-selene', fixture.pinnedKey);
      final otherKey = (await LibCryptoAdapter().identity.generateDeviceIdentity('dev-other')).identityPublicKey;
      await resolver.approve('user-selene', 'dev-other', otherKey);
    });

    await fixture.pumpScreen(tester, until: find.text('selene'), conversationId: 'grp');
    // Only the positive state is labelled in the list: her row has none.
    expect(find.text('Verified'), findsNothing);
    expect(find.text('Not verified'), findsNothing);
  });

  testWidgets('an identity change can be declined, keeping the pinned key', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    await tester.runAsync(() => fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey));

    final keep = find.text('Keep the old one');
    await fixture.pumpScreen(tester, until: keep);
    await tester.tap(keep);
    await tester.pump();
    await fixture.settleUntil(tester, () => fixture.controller.pendingIdentityChangeFor(conv) == null);

    expect(fixture.controller.pendingIdentityChangeFor(conv), isNull);
    final kept = (await tester.runAsync(() => fixture.trust.resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(kept.identityKey, fixture.pinnedKey);
    // The declined key is refused from then on without asking again.
    expect(await tester.runAsync(() => fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey)),
        isFalse);
    expect(fixture.controller.pendingIdentityChangeFor(conv), isNull);
  });

  testWidgets('an unverified contact key change is accepted unverified', (tester) async {
    final fixture = _Fixture();
    await fixture.setUp(tester);
    await tester.runAsync(() => fixture.trust.admit(conv, 'user-selene', 'dev-selene', fixture.servedKey));

    final acceptNewKey = find.text('Accept new number');
    await fixture.pumpScreen(tester, until: acceptNewKey);
    expect(find.text('Verify the new number'), findsNothing);

    await tester.tap(acceptNewKey);
    await tester.pump();
    await fixture.settleUntil(tester, () => fixture.controller.pendingIdentityChangeFor(conv) == null);

    final accepted = (await tester.runAsync(() => fixture.trust.resolver.pinFor('user-selene', 'dev-selene')))!;
    expect(accepted.identityKey, fixture.servedKey);
    expect(accepted.isVerified, isFalse);
  });
}

KeyBundle relayBundle(FakeRelay relay, String handle) {
  final party = relay.partiesByHandle[handle]!;
  return KeyBundle(
    userId: party.userId,
    deviceId: party.deviceId,
    handle: handle,
    identityPublicKey: party.identity.identityPublicKey,
    signedPrekeyBundle: party.identity.signedPrekeyBundle,
  );
}

// Mark as verified, then the careful dialog's box and its Mark as verified.
Future<void> _markVerifiedThroughDialog(WidgetTester tester, _Fixture fixture) async {
  await tester.tap(find.text('Mark as verified'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(SafetyVerifyConfirmDialog.affirmKey));
  await tester.pump();
  await tester.tap(find.byKey(SafetyVerifyConfirmDialog.confirmKey));
  await fixture.settleUntil(tester, () => find.text('Mark as verified').evaluate().isEmpty);
}
