import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/app/app_state.dart';
import 'package:veil_mobile/src/core/crypto/mock_crypto_engine.dart';
import 'package:veil_mobile/src/core/storage/secure_storage_service.dart';

import '../support/fake_account_relay.dart';
import '../support/memory_secure_store.dart';

// L1: a refresh token the relay no longer takes (a rotation answer lost on a
// bad network, a Redis restored from an older snapshot, 31 days unused)
// must not lock the phone out. The device signs in again with its auth key,
// through the gate every 401 goes through; a device the relay no longer
// has signs out once and tries nothing more.

// A keystore whose write of [heldKey] waits for [release].
class _HoldingStore extends MemorySecureStore {
  String? heldKey;
  final Completer<void> reached = Completer<void>();
  final Completer<void> release = Completer<void>();

  @override
  Future<void> write({required String key, required String? value}) async {
    if (key == heldKey) {
      heldKey = null;
      reached.complete();
      await release.future;
    }
    await super.write(key: key, value: value);
  }
}

class _Phone {
  _Phone() {
    relay = FakeAccountRelay(tokenRefresher: () => session.refreshSession());
  }

  late final FakeAccountRelay relay;
  final _HoldingStore store = _HoldingStore();
  late final SecureStorageService storage = SecureStorageService(store);
  late final AppSessionController session = AppSessionController(storage, relay, createDefaultCryptoAdapter());

  String get accessToken => session.state.accessToken!;
  String? get refreshToken => session.state.refreshToken;

  Future<void> register(String handle) async {
    await storage.persistOnboardingAccepted(true);
    await session.bootstrap();
    await session.registerAndAuthenticate(handle: handle);
  }

  // What a 401 on any authed request asks for.
  Future<String?> refreshAfter401() => relay.refreshAccessToken(accessToken);

  int get challenges => relay.callsTo('POST /auth/challenge');
}

void main() {
  test('a refresh that gets no answer keeps the session and its token, and the next one goes through', () async {
    final phone = _Phone();
    await phone.register('atlas');
    final token = phone.refreshToken!;
    phone.relay.failRefreshes = 1;

    expect(await phone.refreshAfter401(), isNull);
    expect(phone.session.state.isAuthenticated, isTrue);
    expect(phone.refreshToken, token, reason: 'the relay may not have rotated it');
    expect((await phone.storage.readSession())!.refreshToken, token);
    expect(await phone.storage.hasDeviceSecretRefs(), isTrue);
    expect(phone.challenges, 1, reason: 'only the registration login; no device-key sign-in for a passing failure');

    final fresh = await phone.refreshAfter401();
    expect(fresh, isNotNull);
    expect(phone.relay.accepts(fresh!), isTrue);
    expect(phone.refreshToken, isNot(token));
    expect(phone.challenges, 1);
  });

  test('a rotation whose answer was lost: the replayed token is refused, and the device key signs in again', () async {
    final phone = _Phone();
    await phone.register('atlas');
    final stale = phone.accessToken;
    // The relay rotates, the answer never arrives; the phone still holds
    // the token the relay now counts as superseded.
    phone.relay.dropRefreshResponses = 1;
    expect(await phone.refreshAfter401(), isNull);
    expect(phone.session.state.isAuthenticated, isTrue);

    // Several requests hit 401 together: one refresh, one sign-in, shared.
    final replacements = await Future.wait([
      phone.relay.refreshAccessToken(stale),
      phone.relay.refreshAccessToken(stale),
      phone.relay.refreshAccessToken(stale),
    ]);

    expect(replacements.toSet(), hasLength(1));
    final fresh = replacements.first;
    expect(fresh, isNotNull, reason: 'locked out for good');
    expect(phone.relay.accepts(fresh!), isTrue);
    expect(phone.challenges, 2, reason: 'one device-key sign-in for all three');
    expect(phone.session.state.isAuthenticated, isTrue);
    expect(phone.accessToken, fresh);
    final kept = await phone.storage.readSession();
    expect(kept!.accessToken, fresh);
    expect(kept.refreshToken, phone.refreshToken);

    // The new family refreshes as usual from then on.
    final next = await phone.relay.refreshAccessToken(fresh);
    expect(next, isNotNull);
    expect(phone.relay.accepts(next!), isTrue);
    expect(phone.challenges, 2);
  });

  test('refresh state the relay lost entirely (Redis restored, 31 days unused) is recovered by the device key', () async {
    final phone = _Phone();
    await phone.register('atlas');
    phone.relay.forgetRefreshTokens();

    final fresh = await phone.refreshAfter401();

    expect(fresh, isNotNull);
    expect(phone.relay.accepts(fresh!), isTrue);
    expect(phone.session.state.isAuthenticated, isTrue);
  });

  test('a device-key sign-in that gets no answer keeps the session for the next try', () async {
    final phone = _Phone();
    await phone.register('atlas');
    phone.relay.forgetRefreshTokens();
    phone.relay.failChallenges = 1;

    expect(await phone.refreshAfter401(), isNull);
    expect(phone.session.state.isAuthenticated, isTrue);
    expect(await phone.storage.hasDeviceSecretRefs(), isTrue);

    expect(await phone.refreshAfter401(), isNotNull);
  });

  test('a sign-out that begins while a renewed pair is written leaves neither token in the keystore', () async {
    final phone = _Phone();
    await phone.register('atlas');
    phone.store.heldKey = 'veil.session.access_token';

    final refreshing = phone.refreshAfter401();
    await phone.store.reached.future;
    final wiping = phone.session.wipeLocalDeviceState();
    phone.store.release.complete();

    expect(await refreshing, isNull);
    await wiping;
    expect(phone.session.state.isAuthenticated, isFalse);
    expect(phone.session.state.accessToken, isNull);
    expect(phone.store.values.keys.where((key) => key.startsWith('veil.session.')), isEmpty);
    expect(await phone.storage.readSession(), isNull);
  });

  group('a device the relay no longer has signs out, once', () {
    Future<void> expectSignedOut(_Phone phone) async {
      expect(phone.session.state.isAuthenticated, isFalse);
      expect(phone.session.state.onboardingAccepted, isTrue);
      expect(await phone.storage.readSession(), isNull);
      expect(await phone.storage.hasDeviceSecretRefs(), isFalse);
    }

    test('revoked, with its refresh state gone: the challenge finds no active device', () async {
      final phone = _Phone();
      await phone.register('atlas');
      phone.relay.devices[phone.session.state.deviceId]!.active = false;
      phone.relay.forgetRefreshTokens();
      final stale = phone.accessToken;

      expect(await phone.relay.refreshAccessToken(stale), isNull);
      await expectSignedOut(phone);
      expect(phone.relay.callsTo('POST /auth/verify'), 1, reason: 'the registration login only');
      final calls = phone.relay.calls.length;
      expect(await phone.relay.refreshAccessToken(stale), isNull);
      expect(phone.relay.calls, hasLength(calls), reason: 'nothing more is tried');
    });

    test('revoked, its refresh token still on file: the refresh says device_not_active', () async {
      final phone = _Phone();
      await phone.register('atlas');
      phone.relay.devices[phone.session.state.deviceId]!.active = false;
      final stale = phone.accessToken;

      expect(await phone.relay.refreshAccessToken(stale), isNull);
      await expectSignedOut(phone);
      expect(phone.challenges, 1, reason: 'no sign-in is tried for a device the relay says is gone');
      final calls = phone.relay.calls.length;
      expect(await phone.relay.refreshAccessToken(stale), isNull);
      expect(phone.relay.calls, hasLength(calls));
    });

    test('its account deleted from another device', () async {
      final phone = _Phone();
      await phone.register('atlas');
      final relay = phone.relay;
      final deviceId = phone.session.state.deviceId!;
      // The relay's side of DELETE /account, made by another device: the
      // account is gone and none of its devices is active.
      relay.userOf(relay.devices[deviceId]!).deleted = true;
      relay.devices[deviceId]!.active = false;
      relay.forgetRefreshTokens();
      final stale = phone.accessToken;

      expect(await relay.refreshAccessToken(stale), isNull);
      await expectSignedOut(phone);
      final calls = relay.calls.length;
      expect(await relay.refreshAccessToken(stale), isNull);
      expect(relay.calls, hasLength(calls));
    });
  });
}
