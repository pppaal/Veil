import 'package:flutter_test/flutter_test.dart';
import 'package:veil_mobile/src/core/crypto/crypto_engine.dart';
import 'package:veil_mobile/src/core/network/veil_api_client.dart';
import 'package:veil_mobile/src/core/storage/conversation_cache_service.dart';
import 'package:veil_mobile/src/features/conversations/data/conversation_models.dart';
import 'package:veil_mobile/src/features/conversations/data/messenger/retry_policy.dart';

final _now = DateTime.utc(2026, 4, 1, 12);

PendingMessageRecord _record({
  int retryCount = 0,
  int answeredFailures = 0,
  MessageDeliveryState state = MessageDeliveryState.pending,
  bool upload = false,
}) =>
    PendingMessageRecord(
      clientMessageId: 'c-1',
      conversationId: 'conv-1',
      senderDeviceId: 'dev-atlas',
      recipientUserId: 'user-selene',
      createdAt: _now,
      retryCount: retryCount,
      answeredFailures: answeredFailures,
      state: state,
      errorMessage: state == MessageDeliveryState.failed ? 'Not sent.' : null,
      attachmentUploadDraft: upload
          ? const AttachmentUploadDraft(filename: 'a.pdf', contentType: 'application/pdf', sizeBytes: 64, sha256: 'h')
          : null,
      envelope: const CryptoEnvelope(
        version: 'veil-envelope-v2',
        conversationId: 'conv-1',
        senderDeviceId: 'dev-atlas',
        recipientUserId: 'user-selene',
        ciphertext: 'ct',
        nonce: 'n',
        messageKind: MessageKind.text,
      ),
    );

// One attempt that failed with [error], as the outbox records it.
PendingMessageRecord _failedAttempt(PendingMessageRecord record, Object error) =>
    afterFailedAttempt(startAttempt(record, _now), error, now: _now, errorMessage: 'failed');

void main() {
  test('transport timeouts and an unreachable network are retried', () {
    expect(shouldRetryAutomatically(VeilApiException('timed out', code: 'network_timeout'), 1), isTrue);
    expect(shouldRetryAutomatically(VeilApiException('offline', code: 'network_unavailable'), 1), isTrue);
    expect(shouldRetryAutomatically(VeilApiException('dropped', code: 'attachment_upload_failed'), 1), isTrue);
  });

  test('server failures follow the status code', () {
    expect(shouldRetryAutomatically(VeilApiException('down', statusCode: 503), 1), isTrue);
    expect(shouldRetryAutomatically(VeilApiException('slow down', statusCode: 429), 1), isTrue);
    expect(shouldRetryAutomatically(VeilApiException('bad', statusCode: 400), 1), isFalse);
    expect(shouldRetryAutomatically(VeilApiException('unknown'), 1), isFalse);
  });

  test('rejections the relay would repeat are never retried', () {
    expect(
      shouldRetryAutomatically(
        VeilApiException('stale', statusCode: 409, code: 'group_epoch_stale'),
        1,
      ),
      isFalse,
    );
    expect(
      shouldRetryAutomatically(VeilApiException('revoked', statusCode: 403, code: 'device_not_active'), 1),
      isFalse,
    );
    expect(
      shouldRetryAutomatically(
        VeilApiException('taken', statusCode: 409, code: 'attachment_id_conflict'),
        1,
      ),
      isFalse,
    );
  });

  test('gives up after the attempt budget and backs off up to 30 seconds', () {
    expect(
      shouldRetryAutomatically(VeilApiException('down', statusCode: 500), maxAutomaticRetryAttempts),
      isFalse,
    );
    expect(
      shouldRetryAutomatically(VeilApiException('dropped', code: 'attachment_upload_failed'), maxAutomaticRetryAttempts),
      isFalse,
    );
    expect(shouldRetryAutomatically(StateError('local failure'), 1), isTrue);
    expect(shouldRetryAutomatically(StateError('local failure'), maxAutomaticRetryAttempts), isFalse);
    expect(retryDelayForAttempt(1), const Duration(seconds: 1));
    expect(retryDelayForAttempt(3), const Duration(seconds: 4));
    expect(retryDelayForAttempt(5), const Duration(seconds: 16));
    expect(retryDelayForAttempt(9), const Duration(seconds: 30));
  });

  test('a send no response came back for is retried for as long as the device is offline', () {
    for (final attempts in [maxAutomaticRetryAttempts, maxAutomaticRetryAttempts + 1, 100]) {
      expect(shouldRetryAutomatically(VeilApiException('timed out', code: 'network_timeout'), attempts), isTrue);
      expect(shouldRetryAutomatically(VeilApiException('offline', code: 'network_unavailable'), attempts), isTrue);
    }
    // A relay that answered is not offline, whatever code it sent.
    expect(
      shouldRetryAutomatically(
        VeilApiException('failed', statusCode: 500, code: 'network_timeout'),
        maxAutomaticRetryAttempts,
      ),
      isFalse,
    );
  });

  test('a gateway answering for a relay that is down counts as offline, past the budget too', () {
    // Cloudflare answers 530 while the tunnel to a sleeping home server is
    // down, 520-524 while the origin does not answer; Caddy 502 while the
    // relay restarts.
    for (final status in [502, 503, 504, 520, 521, 522, 523, 524, 530]) {
      for (final attempts in [1, maxAutomaticRetryAttempts, maxAutomaticRetryAttempts + 1, 6, 100]) {
        expect(shouldRetryAutomatically(VeilApiException('gateway', statusCode: status), attempts), isTrue,
            reason: 'status $status after $attempts attempts');
      }
    }
    // The relay's own failures, and a blob upload, keep the budget.
    expect(shouldRetryAutomatically(VeilApiException('failed', statusCode: 500), maxAutomaticRetryAttempts), isFalse);
    expect(shouldRetryAutomatically(VeilApiException('failed', statusCode: 501), 1), isTrue);
    expect(
      shouldRetryAutomatically(
        VeilApiException('upload', statusCode: 530, code: 'attachment_upload_failed'),
        maxAutomaticRetryAttempts,
      ),
      isFalse,
    );
    // A refusal the relay would repeat is still final.
    expect(shouldRetryAutomatically(VeilApiException('revoked', statusCode: 503, code: 'device_not_active'), 1), isFalse);
  });

  group('statusCode/code table', () {
    // (statusCode, code, retried); the offline codes are in the table below.
    const table = <(int?, String?, bool)>[
      (null, 'attachment_upload_failed', true),
      (null, null, false),
      (null, 'unexpected_code', false),
      (500, null, true),
      (501, 'upstream_failed', true),
      (408, null, true),
      (409, null, true),
      (429, 'rate_limited', true),
      (400, null, false),
      (401, null, false),
      (403, null, false),
      (404, null, false),
      (422, null, false),
      (403, 'device_not_active', false),
      (404, 'attachment_not_found', false),
      (400, 'attachment_upload_invalid', false),
      (null, 'attachment_upload_canceled', false),
      (409, 'attachment_id_conflict', false),
      (403, 'conversation_membership_required', false),
      (403, 'direct_peer_mismatch', false),
      (409, 'group_epoch_stale', false),
      (400, 'group_epoch_required', false),
      (400, 'key_distribution_invalid', false),
      (503, 'device_not_active', false),
    ];
    for (final (statusCode, code, retried) in table) {
      test('status $statusCode, code $code -> ${retried ? 'retried' : 'not retried'}', () {
        final error = VeilApiException('failure', statusCode: statusCode, code: code);
        expect(shouldRetryAutomatically(error, 1), retried);
        expect(shouldRetryAutomatically(error, maxAutomaticRetryAttempts), isFalse,
            reason: 'nothing the relay answered is retried once the attempt budget is spent');
      });
    }

    // No response at all, or a gateway's answer for a relay out of reach:
    // retried within and past the budget.
    const offline = <(int?, String?)>[
      (null, 'network_timeout'),
      (null, 'network_unavailable'),
      (502, 'upstream_failed'),
      (503, null),
      (530, null),
    ];
    for (final (statusCode, code) in offline) {
      test('status $statusCode, code $code -> retried, past the budget too', () {
        final error = VeilApiException('failure', statusCode: statusCode, code: code);
        expect(shouldRetryAutomatically(error, 1), isTrue);
        expect(shouldRetryAutomatically(error, maxAutomaticRetryAttempts), isTrue);
      });
    }
  });

  group('on the record', () {
    test('no response, or a gateway answering for a relay that is down, spends none of the budget', () {
      var record = _record();
      for (final error in [
        VeilApiException('gateway', statusCode: 502),
        VeilApiException('offline', code: 'network_unavailable'),
        VeilApiException('tunnel down', statusCode: 530),
        VeilApiException('timed out', code: 'network_timeout'),
        VeilApiException('gateway', statusCode: 503),
        VeilApiException('origin down', statusCode: 521),
        VeilApiException('gateway', statusCode: 502),
      ]) {
        record = _failedAttempt(record, error);
        expect(record.state, MessageDeliveryState.pending);
      }
      expect(record.answeredFailures, 0);
      expect(record.retryCount, 7, reason: 'every attempt is counted');
      expect(record.nextRetryAt, _now.add(const Duration(seconds: 30)), reason: 'and the backoff grew with each');

      // The relay answers again, refusing for now: one spent, retried.
      record = _failedAttempt(record, VeilApiException('slow down', statusCode: 429));
      expect(record.answeredFailures, 1);
      expect(record.state, MessageDeliveryState.pending);
      expect(record.nextRetryAt, _now.add(const Duration(seconds: 30)));
      expect(record.errorMessage, 'failed');
    });

    test('each failure the relay answered spends one, and the fifth fails the message', () {
      var record = _record();
      for (var attempt = 1; attempt < maxAutomaticRetryAttempts; attempt++) {
        record = _failedAttempt(record, VeilApiException('down', statusCode: 500));
        expect(record.answeredFailures, attempt);
        expect(record.state, MessageDeliveryState.pending);
        expect(record.nextRetryAt, _now.add(retryDelayForAttempt(attempt)));
      }
      record = _failedAttempt(record, VeilApiException('down', statusCode: 500));
      expect(record.answeredFailures, maxAutomaticRetryAttempts);
      expect(record.state, MessageDeliveryState.failed);
      expect(record.nextRetryAt, isNull);
      // A local failure counts too.
      expect(_failedAttempt(_record(answeredFailures: 4), StateError('local')).state, MessageDeliveryState.failed);
    });

    test('a blob upload the storage answered with a gateway status spends one; one with no response does not', () {
      final gateway = VeilApiException('Attachment upload failed: HTTP 502',
          code: 'attachment_upload_failed', statusCode: 502);
      final counted = _failedAttempt(_record(upload: true), gateway);
      expect(counted.answeredFailures, 1);
      expect(counted.state, MessageDeliveryState.uploading);
      expect(_failedAttempt(_record(upload: true, answeredFailures: 4), gateway).state, MessageDeliveryState.failed);
      // A stalled or dropped upload reports no response.
      final stalled = _failedAttempt(
          _record(upload: true, answeredFailures: 4), VeilApiException('stalled', code: 'network_timeout'));
      expect(stalled.answeredFailures, 4);
      expect(stalled.state, MessageDeliveryState.uploading);
    });

    test('a permanent refusal fails the message at once', () {
      final record = _failedAttempt(_record(), VeilApiException('stale', statusCode: 409, code: 'group_epoch_stale'));
      expect(record.state, MessageDeliveryState.failed);
      expect(record.nextRetryAt, isNull);
    });

    test('a failed message sent again starts over; a queued one keeps its counts', () {
      final again = startAttempt(_record(retryCount: 9, answeredFailures: 5, state: MessageDeliveryState.failed), _now);
      expect(again.retryCount, 1);
      expect(again.answeredFailures, 0);
      expect(again.state, MessageDeliveryState.pending);
      expect(again.errorMessage, isNull);
      expect(again.lastAttemptAt, _now);

      final queued = startAttempt(_record(retryCount: 9, answeredFailures: 3), _now);
      expect(queued.retryCount, 10);
      expect(queued.answeredFailures, 3);
      expect(startAttempt(_record(upload: true), _now).state, MessageDeliveryState.uploading);
    });
  });
}
