import 'package:flutter/material.dart';

import '../../../core/theme/veil_theme.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../shared/presentation/veil_ui.dart';

/// What the family-claim banner's "How to check" opens: three plain lines
/// (call the number you already have, or message them in a chat you know
/// is theirs, then compare safety numbers) and one button that opens the
/// safety number page ([onCompare]). The banner never leads straight to
/// "Mark as verified": a parent could read Verify as the app checking for
/// them.
Future<void> showHowToCheckSheet(BuildContext context, {required VoidCallback? onCompare}) async {
  VeilHaptics.selection();
  final compare = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => const HowToCheckSheet(),
  );
  if (compare == true && context.mounted) onCompare?.call();
}

/// The body of [showHowToCheckSheet]; pops true for Compare safety numbers.
class HowToCheckSheet extends StatelessWidget {
  const HowToCheckSheet({super.key});

  // What the tests tap.
  static const compareKey = ValueKey('how-to-check-compare');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(VeilSpace.md, 0, VeilSpace.md, VeilSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.chatHowToCheckTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: VeilSpace.sm),
            // Plain numbered lines, as the move's steps are.
            for (final line in [l10n.chatHowToCheckCall, l10n.chatHowToCheckMessage, l10n.chatHowToCheckCompare])
              Padding(
                padding: const EdgeInsets.only(bottom: VeilSpace.sm),
                child: Text(line, style: theme.textTheme.bodyLarge),
              ),
            const SizedBox(height: VeilSpace.xs),
            VeilButton(
              key: compareKey,
              tone: VeilButtonTone.secondary,
              label: l10n.chatHowToCheckCompareAction,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    );
  }
}
