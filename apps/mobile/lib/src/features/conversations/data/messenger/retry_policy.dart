import 'dart:math';

import '../../../../core/network/veil_api_client.dart';
import 'conversation_peer_bindings.dart';
import 'identity_trust.dart';

const maxAutomaticRetryAttempts = 5;

// Rejections the relay will repeat no matter how often the same frame is
// resent; retrying them only burns battery and hides the failure.
const _permanentRelayErrorCodes = {
  'device_not_active',
  'attachment_not_found',
  'attachment_upload_invalid',
  'attachment_upload_canceled',
  // The id is sealed into the blob, so the relay refusing it is final.
  'attachment_id_conflict',
  'conversation_membership_required',
  'direct_peer_mismatch',
  // A frame encrypted under an old membership epoch can never be accepted;
  // the user re-sends and the new epoch is used.
  'group_epoch_stale',
  'group_epoch_required',
  'key_distribution_invalid',
};

// Failures that carry no HTTP status because no response arrived (request
// timed out, network down, upload connection dropped).
const _transientTransportErrorCodes = {
  'network_timeout',
  'network_unavailable',
  'attachment_upload_failed',
};

// No response arrived at all: the device is offline or the relay out of
// reach. The sealed frame is still valid, so these are retried with backoff
// for as long as that lasts; the attempt budget is for failures the relay
// answered. An upload dropped mid-stream stays under the budget, since each
// retry sends the whole blob again.
const _offlineErrorCodes = {
  'network_timeout',
  'network_unavailable',
};

// What a gateway in front of the relay answers while the relay itself is
// down: Caddy's 502 during a restart, Cloudflare's 5xx (520-524) when the
// origin does not answer and its 530 when the tunnel is down, as when the
// home server sleeps. These count as offline: retried with backoff, outside
// the attempt budget. The relay may still have taken a frame a 502, 504 or
// 524 cut off, but a resend is harmless: it deduplicates by clientMessageId.
// A blob upload stays under the budget, since each retry sends the whole
// blob again.
const _gatewayStatuses = {502, 503, 504, 520, 521, 522, 523, 524, 530};

bool _relayOutOfReach(VeilApiException error) {
  final statusCode = error.statusCode;
  if (statusCode == null) return _offlineErrorCodes.contains(error.code);
  return _gatewayStatuses.contains(statusCode) &&
      error.code != 'attachment_upload_failed' &&
      !_permanentRelayErrorCodes.contains(error.code);
}

bool shouldRetryAutomatically(Object error, int retryCount) {
  if (error is VeilApiException && _relayOutOfReach(error)) {
    return true;
  }
  if (retryCount >= maxAutomaticRetryAttempts) {
    return false;
  }
  // Waits for the user; approving the change, or acknowledging the
  // account, retries the conversation.
  if (error is IdentityChangedException || error is PeerAccountHeldException) {
    return false;
  }
  if (error is! VeilApiException) {
    return true;
  }
  if (_permanentRelayErrorCodes.contains(error.code)) {
    return false;
  }
  final statusCode = error.statusCode;
  if (statusCode != null) {
    return statusCode >= 500 || statusCode == 408 || statusCode == 409 || statusCode == 429;
  }
  return _transientTransportErrorCodes.contains(error.code);
}

Duration retryDelayForAttempt(int retryCount) {
  final seconds = min<int>(30, 1 << (retryCount.clamp(1, 6) - 1));
  return Duration(seconds: seconds);
}
