import 'dart:math';

import '../../../../core/network/veil_api_client.dart';
import '../../../../core/storage/conversation_cache_service.dart';
import '../conversation_models.dart';
import 'conversation_peer_bindings.dart';
import 'identity_trust.dart';

// The attempt budget: how many failed attempts the relay answered a message
// may take before it is marked failed ("Not sent") and waits for the user.
// Attempts that only show the relay out of reach (below) are not counted.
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

// Failures that carry no HTTP status because no response arrived: the
// request timed out or the network was down, or a blob upload failed some
// other way before an answer came (attachment_upload_failed).
const _transientTransportErrorCodes = {
  'network_timeout',
  'network_unavailable',
  'attachment_upload_failed',
};

// No response arrived at all: the device is offline or the relay out of
// reach. A blob upload that stalled or lost its connection is reported the
// same way. The sealed frame is still valid, so these are retried with
// backoff for as long as that lasts, and they are not counted against the
// attempt budget.
const _offlineErrorCodes = {
  'network_timeout',
  'network_unavailable',
};

// What a gateway in front of the relay answers while the relay itself is
// down: Caddy's 502 during a restart, Cloudflare's 5xx (520-524) when the
// origin does not answer and its 530 when the tunnel is down, as when the
// home server sleeps. These count as offline: retried with backoff, and not
// counted against the attempt budget. The relay may still have taken a frame
// a 502, 504 or 524 cut off, but a resend is harmless: it deduplicates by
// clientMessageId. A blob upload the storage answered with one of these is
// counted (attachment_upload_failed), since each retry sends the whole blob
// again.
const _gatewayStatuses = {502, 503, 504, 520, 521, 522, 523, 524, 530};

// No response, or a gateway's answer for a relay that is down: nothing the
// relay itself answered.
bool _relayOutOfReach(VeilApiException error) {
  final statusCode = error.statusCode;
  if (statusCode == null) return _offlineErrorCodes.contains(error.code);
  return _gatewayStatuses.contains(statusCode) &&
      error.code != 'attachment_upload_failed' &&
      !_permanentRelayErrorCodes.contains(error.code);
}

/// Whether a send that failed with [error] is retried on its own, given the
/// failed attempts the relay answered so far, this one included. A relay out
/// of reach is always retried; any other failure only while the budget
/// lasts, and only if sending the same frame again can succeed.
bool shouldRetryAutomatically(Object error, int answeredFailures) {
  if (error is VeilApiException && _relayOutOfReach(error)) {
    return true;
  }
  if (answeredFailures >= maxAutomaticRetryAttempts) {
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

/// The wait before the next automatic retry after attempt [retryCount]:
/// 1 s, doubling with every attempt, answered or not, up to 30 s.
Duration retryDelayForAttempt(int retryCount) {
  final seconds = min<int>(30, 1 << (retryCount.clamp(1, 6) - 1));
  return Duration(seconds: seconds);
}

/// [pending] as an attempt to send it starts at [now]. Every attempt counts
/// in retryCount. A failed message is only sent again on a person's action
/// (a tap on retry, or its conversation sent again once an identity change
/// or a held account is answered); it starts over: both counts go back to
/// none, so it has the whole budget again.
PendingMessageRecord startAttempt(PendingMessageRecord pending, DateTime now) {
  final again = pending.state == MessageDeliveryState.failed;
  return pending.copyWith(
    retryCount: (again ? 0 : pending.retryCount) + 1,
    answeredFailures: again ? 0 : null,
    lastAttemptAt: now,
    nextRetryAt: null,
    state: pending.attachmentUploadDraft != null ? MessageDeliveryState.uploading : MessageDeliveryState.pending,
    errorMessage: null,
  );
}

/// [record] after its attempt at [now] failed with [error]. A failure the
/// relay answered is counted against the budget; one that shows the relay
/// out of reach is not. The message is failed, waiting for the user, when
/// [shouldRetryAutomatically] says no; otherwise it waits
/// [retryDelayForAttempt] and is tried again.
PendingMessageRecord afterFailedAttempt(
  PendingMessageRecord record,
  Object error, {
  required DateTime now,
  required String errorMessage,
}) {
  final outOfReach = error is VeilApiException && _relayOutOfReach(error);
  final answeredFailures = outOfReach ? record.answeredFailures : record.answeredFailures + 1;
  final retry = shouldRetryAutomatically(error, answeredFailures);
  return record.copyWith(
    answeredFailures: answeredFailures,
    state: !retry
        ? MessageDeliveryState.failed
        : record.attachmentUploadDraft == null
            ? MessageDeliveryState.pending
            : MessageDeliveryState.uploading,
    nextRetryAt: retry ? now.add(retryDelayForAttempt(record.retryCount)) : null,
    errorMessage: errorMessage,
  );
}
