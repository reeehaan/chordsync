import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';

/// Asks "Log out?" and answers true only when the person confirms.
Future<bool> confirmLogOut(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => const _LogOutDialog(),
  );
  return confirmed ?? false;
}

class _LogOutDialog extends StatelessWidget {
  const _LogOutDialog();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme.apply(
      bodyColor: ChordSyncColors.textPrimary,
      displayColor: ChordSyncColors.textPrimary,
    );
    return Dialog(
      backgroundColor: ChordSyncColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChordSyncColors.surfaceAlt,
              ),
              child: Icon(Icons.logout, color: ChordSyncColors.brand, size: 28),
            ),
            const SizedBox(height: 16),
            Text(
              'Log out?',
              style: textTheme.headlineSmall?.copyWith(
                fontFamily: ChordSyncTypography.displayFamily,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "You'll need a new email code to log back in.",
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: ChordSyncColors.textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: const StadiumBorder(),
                      foregroundColor: ChordSyncColors.textPrimary,
                      side: BorderSide(color: ChordSyncColors.cardEdge),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Haptics.light();
                      Navigator.of(context).pop(true);
                    },
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: const StadiumBorder(),
                      backgroundColor: ChordSyncColors.error,
                      foregroundColor: ChordSyncColors.dark
                          ? ChordSyncColors.background
                          : Colors.white,
                    ),
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Log out'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
