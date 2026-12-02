import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/veil_config.dart';
import '../../core/crypto/crypto_engine.dart';
import '../../core/errors/user_facing_error.dart';
import '../../core/network/http_transport.dart' show TransportErrorCode;
import '../../core/network/veil_api_client.dart';
import '../../core/security/device_step_up.dart';
import '../../core/storage/conversation_cache_service.dart';
import '../../core/storage/secure_storage_service.dart';
import '../../features/attachments/data/attachment_temp_file_store.dart';
import '../app_session_state.dart';

class AppSessionController extends StateNotifier<AppSessionState> {
  AppSessionController(
    this._storage,
    this._apiClient,
    this._cryptoAdapter, {
    ConversationCacheService? cacheService,
    AttachmentTempFileStore? attachmentTempFileStore,
    VoidCallback? onLocalCacheMaterialChanged,
    Duration transferRetryDelay = const Duration(seconds: 2),
    Duration transferApprovalWait = const Duration(minutes: 2),
  })  : _cacheService = cacheService,
        _attachmentTempFileStore = attachmentTempFileStore,
        _onLocalCacheMaterialChanged = onLocalCacheMaterialChanged,
        _transferRetryDelay = transferRetryDelay,
        _transferApprovalWait = transferApprovalWait,
        super(const AppSessionState());

  final SecureStorageService _storage;
  final VeilApiClient _apiClient;
  final CryptoAdapter _cryptoAdapter;
  final ConversationCacheService? _cacheService;
  final AttachmentTempFileStore? _attachmentTempFileStore;
  final VoidCallback? _onLocalCacheMaterialChanged;
  final Duration _transferRetryDelay;
  final Duration _transferApprovalWait;
  late final DeviceStepUp _stepUp = DeviceStepUp(
    storage: _storage,
    signer: _cryptoAdapter.deviceAuth,
    apiClient: _apiClient,
  );

  // The transfer this new device claimed, mirrored in the keystore from the
  // moment the relay accepted the claim until the first login on the new
  // device succeeded (see PendingTransferRecord).
  PendingTransferRecord? _pendingTransfer;

  /// The claim this device made and has not finished, also after the app was
  /// stopped, so the transfer screen can offer to complete it.
  PendingTransferRecord? get pendingTransfer => _pendingTransfer;

  // The completion of a claim that is running now (see
  // completeTransferAndAuthenticate).
  ({String claimId, Future<void> done})? _transferRun;

  // Attempts of /device-transfer/complete through network failures and 5xx.
  static const _maxTransientTransferAttempts = 3;

  Future<void> bootstrap() async {
    final runtimeConfigurationError = VeilConfig.runtimeConfigurationError;
    if (runtimeConfigurationError != null) {
      state = AppSessionState(
        onboardingAccepted: await _storage.readOnboardingAccepted(),
        locked: true,
        initializing: false,
        errorMessage: runtimeConfigurationError,
      );
      return;
    }

    final session = await _storage.readSession();
    final onboardingAccepted = await _storage.readOnboardingAccepted();
    final privacyConsentAccepted = await _storage.readPrivacyConsent();
    state = AppSessionState(
      accessToken: session?.accessToken,
      refreshToken: session?.refreshToken,
      userId: session?.userId,
      deviceId: session?.deviceId,
      handle: session?.handle,
      displayName: session?.displayName,
      onboardingAccepted: onboardingAccepted,
      privacyConsentAccepted: privacyConsentAccepted,
      locked: session != null,
      initializing: false,
    );

    if (session == null) {
      _pendingTransfer = await _storage.readPendingTransfer();
      // The relay moved the account to this device's keys, or may have (a
      // /complete went unanswered): finish the login it was waiting for when
      // the app stopped, or ask the relay again, whatever the claim window.
      if (_pendingTransfer?.mayBeCommitted ?? false) {
        unawaited(resumePendingTransfer().catchError((Object _) {}));
      }
    }
  }

  Future<void> acceptOnboarding() async {
    await _storage.persistOnboardingAccepted(true);
    state = state.copyWith(onboardingAccepted: true);
  }

  Future<void> acceptPrivacyConsent() async {
    await _storage.persistPrivacyConsent(true);
    state = state.copyWith(privacyConsentAccepted: true);
  }

  /// [deviceName] is the label the relay lists this device under, in the
  /// user's language; without one the device is listed by its platform.
  Future<void> registerAndAuthenticate({
    required String handle,
    String? displayName,
    String? deviceName,
  }) async {
    state = state.copyWith(
        errorMessage: null, authFlowStage: AuthFlowStage.generatingKeys);

    try {
      final materialSeed =
          'device-material-${DateTime.now().microsecondsSinceEpoch}';
      final identity =
          await _cryptoAdapter.identity.generateDeviceIdentity(materialSeed);
      final authKeyMaterial =
          await _cryptoAdapter.deviceAuth.generateAuthKeyMaterial();

      await _storage.persistDeviceSecretRefs(
        identityPrivateRef: identity.identityPrivateKeyRef,
        authPrivateKey: authKeyMaterial.privateKey,
        authPublicKey: authKeyMaterial.publicKey,
      );

      state = state.copyWith(authFlowStage: AuthFlowStage.registering);
      // The display name stays on this device as the user's nickname; the
      // relay learns the handle and keys only.
      final registered = await _apiClient.register({
        'handle': handle,
        'deviceName': _deviceLabel(deviceName),
        'platform': _platformName(),
        'publicIdentityKey': identity.identityPublicKey,
        'signedPrekeyBundle': identity.signedPrekeyBundle,
        'authPublicKey': authKeyMaterial.publicKey,
      });
      final registeredDeviceId = registered['deviceId'] as String;

      state = state.copyWith(authFlowStage: AuthFlowStage.requestingChallenge);
      final challenge = await _apiClient.challenge({
        'handle': handle,
        'deviceId': registeredDeviceId,
      });
      state = state.copyWith(authFlowStage: AuthFlowStage.verifying);
      final proof = await _cryptoAdapter.deviceAuth.signChallenge(
        challenge: challenge['challenge'] as String,
        keyMaterial: authKeyMaterial,
      );
      final verified = await _apiClient.verify({
        'challengeId': challenge['challengeId'],
        'deviceId': registeredDeviceId,
        'signature': proof,
      });

      await _storage.persistSession(
        accessToken: verified['accessToken'] as String,
        refreshToken: verified['refreshToken'] as String?,
        userId: verified['userId'] as String,
        deviceId: verified['deviceId'] as String,
        handle: handle,
        displayName: displayName,
      );

      state = state.copyWith(
        accessToken: verified['accessToken'] as String,
        refreshToken: verified['refreshToken'] as String?,
        userId: verified['userId'] as String,
        deviceId: verified['deviceId'] as String,
        handle: handle,
        displayName: displayName,
        locked: false,
        initializing: false,
        authFlowStage: AuthFlowStage.complete,
        errorMessage: null,
      );
    } catch (error) {
      final handled = await handleSecurityException(error);
      state = state.copyWith(
        errorMessage: handled ? null : formatUserFacingError(error),
        initializing: false,
        authFlowStage: AuthFlowStage.idle,
      );
      rethrow;
    }
  }

  void lock() {
    state = state.copyWith(locked: true);
  }

  /// The user's own nickname, which only this device knows.
  Future<void> updateLocalNickname(String nickname) async {
    final value = nickname.isEmpty ? null : nickname;
    await _storage.persistLocalNickname(value);
    state = state.copyWith(displayName: value);
  }

  void unlock() {
    state = state.copyWith(locked: false);
  }

  /// Revokes this device, signed with its auth key (C-PROOF). Local state
  /// is wiped only once the relay revoked it (or already had): wiping a
  /// device the relay still counts as active would leave the account with
  /// an active device nobody holds, and there is no recovery.
  Future<void> revokeCurrentDevice() async {
    final accessToken = state.accessToken;
    final deviceId = state.deviceId;
    final handle = state.handle;
    if (accessToken == null || deviceId == null || handle == null) {
      return;
    }

    await _keepLocalStateUnlessDone(() async {
      final proof = await _stepUp.proof(
        handle: handle,
        deviceId: deviceId,
        purpose: DeviceStepUpPurpose.deviceRevoke(deviceId),
      );
      await _apiClient.revokeDevice(accessToken, deviceId, proof: proof);
    });
    await _clearLocalState(
      preserveOnboardingAccepted: true,
      preservePin: false,
    );
  }

  /// Deletes the account, signed with this device's auth key (C-PROOF).
  /// Local state is wiped only once the relay deleted it: a refused or
  /// unanswered request leaves the account alive, and this device is the
  /// only way back into it.
  Future<void> deleteAccount() async {
    final accessToken = state.accessToken;
    final deviceId = state.deviceId;
    final handle = state.handle;
    if (accessToken == null || deviceId == null || handle == null) {
      return;
    }

    await _keepLocalStateUnlessDone(() async {
      final proof = await _stepUp.proof(
        handle: handle,
        deviceId: deviceId,
        purpose: DeviceStepUpPurpose.accountDelete,
      );
      await _apiClient.deleteAccount(accessToken, proof: proof);
    });
    await _clearLocalState(
      preserveOnboardingAccepted: false,
      preservePin: false,
    );
  }

  // Runs an irreversible request. When it fails the device keeps its state,
  // unless the relay says the device is no longer active (which wipes it, as
  // everywhere), and the error is rethrown for the screen to show.
  Future<void> _keepLocalStateUnlessDone(
    Future<void> Function() request,
  ) async {
    try {
      await request();
    } catch (error) {
      final handled = await handleSecurityException(error);
      if (!handled) {
        state = state.copyWith(errorMessage: formatUserFacingError(error));
      }
      rethrow;
    }
  }

  Future<void> logout() async {
    final accessToken = state.accessToken;
    final refreshToken = state.refreshToken;
    if (accessToken != null) {
      try {
        await _apiClient.logoutAuth(accessToken, refreshToken: refreshToken);
      } catch (_) {
        // Server-side revoke is best-effort; local wipe must still proceed.
      }
    }
    await _clearLocalState(
      preserveOnboardingAccepted: true,
      preservePin: true,
    );
  }

  /// A fresh access token for this device, or null when none can be had
  /// now. Runs inside the API client's TokenRefreshGate, so concurrent
  /// callers share one attempt (L1).
  ///
  /// The stored refresh token is exchanged first. When no answer comes back
  /// (no network, a timeout, a 5xx) the token is kept for the next try: the
  /// relay may not have rotated it. When the relay refuses it (401, as
  /// after a lost rotation answer, a Redis restored from an older snapshot
  /// or 31 days unused), the device signs in again with its auth key
  /// through the challenge the relay offers every device. A relay that says
  /// the device is no longer active, or no longer knows it under its
  /// handle (revoked, or the account deleted), signs this device out as
  /// everywhere else, which ends every retry.
  Future<String?> refreshSession() async {
    final deviceId = state.deviceId;
    final handle = state.handle;
    if (deviceId == null || handle == null) return null;
    final wipes = _storage.wipesBegun;
    bool stillThisSession() => _storage.wipesBegun == wipes && state.deviceId == deviceId;

    final refreshToken = state.refreshToken;
    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        final refreshed = await _apiClient.refreshAuth(refreshToken);
        final newAccess = refreshed['accessToken'] as String?;
        if (newAccess == null || newAccess.isEmpty || !stillThisSession()) return null;
        return _adoptTokens(newAccess, refreshed['refreshToken'] as String?, wipes: wipes);
      } on VeilApiException catch (error) {
        if (error.code == 'device_not_active') {
          await _signOutInactiveDevice(wipes);
          return null;
        }
        // No answer, or one that says nothing about the token: kept.
        if (error.statusCode != 401) return null;
      } catch (_) {
        return null;
      }
    }
    if (!stillThisSession()) return null;
    return _signInWithDeviceKey(handle: handle, deviceId: deviceId, wipes: wipes);
  }

  // The login every device has: a fresh challenge from the relay, signed
  // with the auth key in the keystore, exchanged for a new token pair (as
  // _loginAsTransferredDevice does on a new device).
  Future<String?> _signInWithDeviceKey({
    required String handle,
    required String deviceId,
    required int wipes,
  }) async {
    final stored = await _storage.readAuthKeyMaterial();
    if (stored == null) return null;
    try {
      final challenge = await _apiClient.challenge({'handle': handle, 'deviceId': deviceId});
      final proof = await _cryptoAdapter.deviceAuth.signChallenge(
        challenge: challenge['challenge'] as String,
        keyMaterial: DeviceAuthKeyMaterial(publicKey: stored.publicKey, privateKey: stored.privateKey),
      );
      final verified = await _apiClient.verify({
        'challengeId': challenge['challengeId'],
        'deviceId': deviceId,
        'signature': proof,
      });
      final newAccess = verified['accessToken'] as String?;
      if (newAccess == null ||
          newAccess.isEmpty ||
          verified['deviceId'] != deviceId ||
          _storage.wipesBegun != wipes ||
          state.deviceId != deviceId) {
        return null;
      }
      return _adoptTokens(newAccess, verified['refreshToken'] as String?, wipes: wipes);
    } on VeilApiException catch (error) {
      // The relay asked about this very device and handle: it has been
      // revoked, moved to another phone or its account deleted.
      if (error.code == 'device_not_active' || error.code == 'active_device_not_found') {
        await _signOutInactiveDevice(wipes);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // A sign-out that begins while the pair is written deletes it afterwards
  // (SecureStorageService.updateAccessTokens), and the state stays signed out.
  Future<String?> _adoptTokens(String accessToken, String? refreshToken, {required int wipes}) async {
    final stored = await _storage.updateAccessTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      unlessWipedSince: wipes,
    );
    if (!stored) return null;
    state = state.copyWith(
      accessToken: accessToken,
      refreshToken: refreshToken ?? state.refreshToken,
    );
    return accessToken;
  }

  // What a device_not_active answer does anywhere (handleSecurityException),
  // unless a sign-out has already begun since the attempt started.
  Future<void> _signOutInactiveDevice(int wipes) async {
    if (_storage.wipesBegun != wipes) return;
    await _clearLocalState(preserveOnboardingAccepted: true, preservePin: false);
  }

  Future<void> wipeLocalDeviceState() async {
    await _clearLocalState(
      preserveOnboardingAccepted: false,
      preservePin: false,
    );
  }

  Future<bool> handleSecurityException(Object error) async {
    final code = extractVeilApiErrorCode(error);
    if (code == 'device_not_active') {
      await _clearLocalState(
        preserveOnboardingAccepted: true,
        preservePin: false,
      );
      return true;
    }

    // A transfer refusal never drops the claimed keys: once the relay has
    // committed the transfer they are the only keys the account trusts. The
    // next claim replaces them, once the relay cannot have committed them
    // (see claimTransfer).
    return false;
  }

  Future<void> _clearLocalState({
    required bool preserveOnboardingAccepted,
    required bool preservePin,
  }) async {
    await _storage.wipeLocalDeviceState(
      preserveOnboardingAccepted: preserveOnboardingAccepted,
      preservePin: preservePin,
    );
    await _cacheService?.clearAll();
    await _attachmentTempFileStore?.purgeAll();
    _onLocalCacheMaterialChanged?.call();
    _pendingTransfer = null;
    state = state.copyWith(
      accessToken: null,
      refreshToken: null,
      userId: null,
      deviceId: null,
      handle: null,
      displayName: null,
      errorMessage: null,
      locked: true,
      onboardingAccepted:
          preserveOnboardingAccepted ? state.onboardingAccepted : false,
      privacyConsentAccepted:
          preserveOnboardingAccepted ? state.privacyConsentAccepted : false,
      authFlowStage: AuthFlowStage.idle,
    );
  }

  Future<TransferClaimResult> claimTransfer({
    required String sessionId,
    required String transferToken,
    String? deviceName,
  }) async {
    state = state.copyWith(errorMessage: null);

    try {
      if (!VeilConfig.hasApi) {
        throw StateError('API mode is required for device transfer.');
      }
      // The relay already moved an account to the keys of a transfer whose
      // login has not finished, or may have (a /complete went unanswered); a
      // new claim must not replace them.
      final pending = _pendingTransfer ?? await _storage.readPendingTransfer();
      if (pending != null && pending.isCompleted) {
        throw StateError('Finish the transfer this device already completed before entering another code.');
      }
      if (pending != null && pending.mayBeCommitted) {
        throw StateError('Finish the transfer this device already started before entering another code.');
      }
      // The relay keeps the first claim of a session and ends the session on
      // a second one, so the claim this device holds is completed instead.
      if (pending != null && !pending.ended && pending.sessionId == sessionId) {
        throw StateError('This device already entered this transfer code. Complete the transfer on this device.');
      }

      final materialSeed =
          'device-transfer-${DateTime.now().microsecondsSinceEpoch}';
      final identity =
          await _cryptoAdapter.identity.generateDeviceIdentity(materialSeed);
      final authKeyMaterial =
          await _cryptoAdapter.deviceAuth.generateAuthKeyMaterial();
      final authProof = await _cryptoAdapter.deviceAuth.signChallenge(
        challenge: 'transfer-claim:$sessionId:$transferToken',
        keyMaterial: authKeyMaterial,
      );

      final claimed = await _apiClient.claimTransfer({
        'sessionId': sessionId,
        'transferToken': transferToken,
        'newDeviceName': _deviceLabel(deviceName),
        'platform': _platformName(),
        'publicIdentityKey': identity.identityPublicKey,
        'signedPrekeyBundle': identity.signedPrekeyBundle,
        'authPublicKey': authKeyMaterial.publicKey,
        'authProof': authProof,
      });

      final record = PendingTransferRecord(
        sessionId: sessionId,
        transferToken: transferToken,
        claimId: claimed['claimId'] as String,
        claimantFingerprint: claimed['claimantFingerprint'] as String,
        expiresAt: DateTime.parse(claimed['expiresAt'] as String),
        identity: identity,
        authKey: authKeyMaterial,
      );
      // Kept before anything else can fail: the relay holds this claim now,
      // and a second claim would end the transfer session.
      await _storage.persistPendingTransfer(record);
      _pendingTransfer = record;

      return TransferClaimResult(
        claimId: record.claimId,
        claimantFingerprint: record.claimantFingerprint,
        expiresAt: record.expiresAt,
      );
    } catch (error) {
      final handled = await handleSecurityException(error);
      state = state.copyWith(
          errorMessage: handled ? null : formatUserFacingError(error));
      rethrow;
    }
  }

  /// Completes the transfer this device claimed and logs in as the new
  /// device (C-TRANSFER-RETRY). The relay's answer to /complete is kept
  /// before the login starts, so a failed or interrupted login is redone
  /// without completing again. /complete itself is retried after a network
  /// failure or a 5xx (the relay answers an identical retry with the same
  /// completion), and polled while the old device has not approved yet. Any
  /// other refusal stops; the claimed keys stay until the next claim.
  /// Whether the relay may have committed meanwhile is kept with the claim
  /// ([PendingTransferRecord.completionOutcomeUnknown]): such a claim is
  /// completed whatever its window says, until the relay answers
  /// `transfer_session_inactive` ([PendingTransferRecord.ended]).
  ///
  /// A call made while the same claim is still being completed (the login
  /// resumed at start and a tap on the transfer screen, say) joins that run
  /// rather than logging in a second time.
  Future<void> completeTransferAndAuthenticate({
    required String sessionId,
    required String transferToken,
    required String claimId,
  }) {
    final running = _transferRun;
    if (running != null && running.claimId == claimId) {
      return running.done;
    }
    final done = _completeTransferAndAuthenticate(
      sessionId: sessionId,
      transferToken: transferToken,
      claimId: claimId,
    );
    _transferRun = (claimId: claimId, done: done);
    return done.whenComplete(() {
      if (identical(_transferRun?.done, done)) _transferRun = null;
    });
  }

  Future<void> _completeTransferAndAuthenticate({
    required String sessionId,
    required String transferToken,
    required String claimId,
  }) async {
    state = state.copyWith(errorMessage: null);

    try {
      if (!VeilConfig.hasApi) {
        throw StateError('API mode is required for device transfer.');
      }

      var record = _pendingTransfer ?? await _storage.readPendingTransfer();
      if (record == null ||
          record.sessionId != sessionId ||
          record.transferToken != transferToken ||
          record.claimId != claimId) {
        throw StateError('Claim this new device before completion.');
      }
      _pendingTransfer = record;

      if (!record.isCompleted) {
        final completionProof = await _cryptoAdapter.deviceAuth.signChallenge(
          challenge: 'transfer-complete:$sessionId:$claimId:$transferToken',
          keyMaterial: record.authKey,
        );
        // From the moment the request leaves, the relay may commit the
        // transfer to these keys without this device ever hearing so. Kept
        // first, so a lost answer or a stopped app asks the relay again
        // rather than trusting the claim window.
        if (!record.completionOutcomeUnknown) {
          record = record.withCompletionOutcomeUnknown(true);
          await _storage.persistPendingTransfer(record);
          _pendingTransfer = record;
        }
        final Map<String, dynamic> completed;
        try {
          completed = await _completeTransferRequest({
            'sessionId': sessionId,
            'transferToken': transferToken,
            'claimId': claimId,
            'authProof': completionProof,
          });
        } on VeilApiException catch (error) {
          await _recordCompletionRefusal(record, error);
          rethrow;
        }
        record = record.completedAs(
          newDeviceId: completed['newDeviceId'] as String,
          handle: completed['handle'] as String,
        );
        await _storage.persistPendingTransfer(record);
        _pendingTransfer = record;
      }

      await _loginAsTransferredDevice(record);
    } catch (error) {
      final handled = await handleSecurityException(error);
      state = state.copyWith(
          errorMessage: handled ? null : formatUserFacingError(error));
      rethrow;
    }
  }

  /// Finishes a transfer the relay committed, or may have, when the app
  /// stopped before the first login on this device: the login is redone, or
  /// /complete sent again, which the relay answers with the completion it
  /// made however long ago the claim window closed. Does nothing without one.
  Future<void> resumePendingTransfer() async {
    final record = _pendingTransfer ?? await _storage.readPendingTransfer();
    if (record == null || !record.mayBeCommitted || state.isAuthenticated) {
      return;
    }
    await completeTransferAndAuthenticate(
      sessionId: record.sessionId,
      transferToken: record.transferToken,
      claimId: record.claimId,
    );
  }

  // Answers to /complete that show the relay has not committed the claim:
  // its session is open and has not reached the completion.
  static const _uncommittedRefusals = {
    'transfer_approval_required',
    'transfer_claim_required',
    'transfer_token_invalid',
  };

  // A refusal showing the relay did not commit the claim settles what an
  // unanswered /complete left open; `transfer_session_inactive` ends the
  // claim for good. Anything else (a 5xx, a lost answer, a refusal this
  // build cannot place) leaves the outcome for the relay to settle later.
  Future<void> _recordCompletionRefusal(
    PendingTransferRecord record,
    VeilApiException error,
  ) async {
    final PendingTransferRecord settled;
    if (error.code == 'transfer_session_inactive') {
      settled = record.endedByRelay();
    } else if (_uncommittedRefusals.contains(error.code)) {
      settled = record.withCompletionOutcomeUnknown(false);
    } else {
      return;
    }
    try {
      await _storage.persistPendingTransfer(settled);
      _pendingTransfer = settled;
    } catch (_) {
      // Left as it was, outcome unknown: the relay is asked again, and the
      // refusal itself is what the caller reports.
    }
  }

  Future<Map<String, dynamic>> _completeTransferRequest(
    Map<String, dynamic> body,
  ) async {
    final waiting = Stopwatch()..start();
    var transientFailures = 0;
    while (true) {
      try {
        return await _apiClient.completeTransfer(body);
      } on VeilApiException catch (error) {
        if (error.code == 'transfer_approval_required') {
          if (waiting.elapsed >= _transferApprovalWait) rethrow;
        } else if (_isTransientTransferFailure(error)) {
          transientFailures += 1;
          if (transientFailures >= _maxTransientTransferAttempts) rethrow;
        } else {
          rethrow;
        }
      }
      await Future<void>.delayed(_transferRetryDelay);
    }
  }

  static bool _isTransientTransferFailure(VeilApiException error) {
    final status = error.statusCode;
    if (status != null) return status >= 500;
    return error.code == TransportErrorCode.unavailable ||
        error.code == TransportErrorCode.timeout;
  }

  Future<void> _loginAsTransferredDevice(PendingTransferRecord record) async {
    final newDeviceId = record.newDeviceId!;
    final handle = record.handle!;
    final challenge = await _apiClient.challenge({
      'handle': handle,
      'deviceId': newDeviceId,
    });
    final proof = await _cryptoAdapter.deviceAuth.signChallenge(
      challenge: challenge['challenge'] as String,
      keyMaterial: record.authKey,
    );
    final verified = await _apiClient.verify({
      'challengeId': challenge['challengeId'],
      'deviceId': newDeviceId,
      'signature': proof,
    });

    await _storage.persistDeviceSecretRefs(
      identityPrivateRef: record.identity.identityPrivateKeyRef,
      authPrivateKey: record.authKey.privateKey,
      authPublicKey: record.authKey.publicKey,
    );
    await _storage.persistSession(
      accessToken: verified['accessToken'] as String,
      refreshToken: verified['refreshToken'] as String?,
      userId: verified['userId'] as String,
      deviceId: verified['deviceId'] as String,
      handle: handle,
    );
    await _storage.clearPendingTransfer();
    _pendingTransfer = null;

    state = state.copyWith(
      accessToken: verified['accessToken'] as String,
      refreshToken: verified['refreshToken'] as String?,
      userId: verified['userId'] as String,
      deviceId: verified['deviceId'] as String,
      handle: handle,
      displayName: null,
      locked: false,
      initializing: false,
      errorMessage: null,
    );
  }
}

// The label a device is listed under: the one its screen chose, in the
// user's language, or else the name the platform itself goes by.
String _deviceLabel(String? chosen) {
  final label = chosen?.trim() ?? '';
  return label.isEmpty ? _platformLabel() : label;
}

// The platform's own name for a device, written the same in every language.
String _platformLabel() {
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isAndroid) return 'Android';
  if (Platform.isWindows) return 'Windows';
  if (Platform.isMacOS) return 'macOS';
  if (Platform.isLinux) return 'Linux';
  return _platformName();
}

String _platformName() {
  if (Platform.isIOS) {
    return 'ios';
  }
  if (Platform.isAndroid) {
    return 'android';
  }
  if (Platform.isWindows) {
    return 'windows';
  }
  if (Platform.isMacOS) {
    return 'macos';
  }
  if (Platform.isLinux) {
    return 'linux';
  }
  return 'unknown';
}

class TransferClaimResult {
  const TransferClaimResult({
    required this.claimId,
    required this.claimantFingerprint,
    required this.expiresAt,
  });

  final String claimId;
  final String claimantFingerprint;
  final DateTime expiresAt;
}
