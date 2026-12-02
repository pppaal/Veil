import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_state.dart';
import '../../../core/safety/handle_lookalike.dart';
import '../../../core/theme/veil_theme.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../conversations/presentation/peer_names.dart';
import '../application/relationship.dart';
import '../data/safety_providers.dart';
import 'opening_hold.dart';

/// Whether marking [userId] (listed as [handle]) verified in
/// [conversationId] calls for the careful dialog: they are new or changed,
/// the chat is still a message request, it holds a family or new-phone
/// claim, or their handle reads as a saved or verified account's. A
/// scammer can send their own code or number, so there the dialog says
/// that nothing sent proves who someone is. Also careful while the trust
/// layer has not read what it knows, or could not.
bool verifyNeedsCare(WidgetRef ref, {required String conversationId, required String userId, required String handle}) {
  final trust = ref.read(contactTrustProvider);
  final chat = ref.read(messengerControllerProvider).conversationById(conversationId);
  if (chat == null || !trust.ready || trust.degraded) return true;
  if (trust.isRequest(conversationId) || trust.claimHolds(conversationId)) return true;
  final relationship = trust.relationshipAt(userId, handle, chat: chat, at: ref.read(wallClockProvider)());
  if (relationship == Relationship.newContact || relationship == Relationship.changed) return true;
  final name = ref.read(peerNamesProvider).accountName(userId, handle);
  return findLookalike(handle, name, trust.anchorsFor(chat), peerUserId: userId) != null;
}

/// Asks before [peer] is marked verified, from "Mark as verified" or a
/// pasted code that matched: one tap never verifies anyone. True only when
/// the user chose Mark as verified.
Future<bool> confirmMarkVerified(BuildContext context, {required String peer, required bool careful}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => SafetyVerifyConfirmDialog(peer: peer, careful: careful),
  );
  return confirmed ?? false;
}

/// The dialog [confirmMarkVerified] opens. Cancel has the focus, and Mark
/// as verified stays off while the dialog opens and a moment after
/// (OpeningHold): the second tap of a double tap on the button that opened
/// it can land on it. When [careful], it says that a code or number someone
/// sends proves nothing and Mark as verified stays off until the user ticks
/// that they saw the phone or called the number they already have.
class SafetyVerifyConfirmDialog extends StatefulWidget {
  const SafetyVerifyConfirmDialog({super.key, required this.peer, required this.careful});

  // What the tests tap.
  static const affirmKey = ValueKey('safety-verify-affirm');
  static const confirmKey = ValueKey('safety-verify-confirm');

  /// What the page calls the person: their name, or their handle with "@".
  final String peer;
  final bool careful;

  @override
  State<SafetyVerifyConfirmDialog> createState() => _SafetyVerifyConfirmDialogState();
}

class _SafetyVerifyConfirmDialogState extends State<SafetyVerifyConfirmDialog> {
  bool _affirmed = false;

  @override
  Widget build(BuildContext context) => OpeningHold(builder: _build);

  Widget _build(BuildContext context, bool armed) {
    final l10n = AppLocalizations.of(context);
    final ready = armed && (!widget.careful || _affirmed);
    return AlertDialog(
      title: Text(l10n.safetyVerifyConfirmTitle(widget.peer)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.careful ? l10n.safetyVerifyCareful : l10n.safetyVerifyConfirmBody(widget.peer)),
            if (widget.careful) ...[
              const SizedBox(height: VeilSpace.xs),
              CheckboxListTile(
                key: SafetyVerifyConfirmDialog.affirmKey,
                value: _affirmed,
                // A tap that lands while the dialog opens ticks nothing.
                onChanged: (value) {
                  if (armed) setState(() => _affirmed = value ?? false);
                },
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l10n.safetyVerifyAffirm),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.safetyNumbersCancel),
        ),
        TextButton(
          key: SafetyVerifyConfirmDialog.confirmKey,
          onPressed: ready ? () => Navigator.of(context).pop(true) : null,
          child: Text(l10n.safetyNumbersMarkVerified),
        ),
      ],
    );
  }
}
