import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';

/// "Good evening, / Rehan" with the account button.
class HomeGreetingHeader extends StatelessWidget {
  const HomeGreetingHeader({
    super.key,
    required this.name,
    this.accountButton,
    this.now,
  });

  /// The person's first name; empty when not known yet.
  final String name;

  /// The account button, when the app has accounts. Without one, the person's
  /// initial is shown instead.
  final Widget? accountButton;

  /// The time of day for the greeting. Tests set it.
  final DateTime Function()? now;

  static String greetingFor(DateTime time) {
    final hour = time.hour;
    if (hour < 12) return 'Good morning,';
    if (hour < 18) return 'Good afternoon,';
    return 'Good evening,';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final first = name.trim().isEmpty
        ? ''
        : name.trim().split(RegExp(r'\s+')).first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  greetingFor((now ?? DateTime.now)()),
                  style: textTheme.bodyLarge?.copyWith(
                    color: ChordSyncColors.textSecondary,
                  ),
                ),
                Text(
                  first.isEmpty ? 'Welcome' : first,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.displayMedium,
                ),
              ],
            ),
          ),
        ),
        accountButton ??
            _RoundButton(
              tooltip: null,
              onPressed: null,
              filled: true,
              child: Text(
                first.isEmpty ? '♪' : first[0].toUpperCase(),
                style: TextStyle(
                  fontFamily: ChordSyncTypography.displayFamily,
                  fontWeight: FontWeight.w700,
                  fontSize: 20,
                  color: ChordSyncColors.brand,
                ),
              ),
            ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.child,
    required this.onPressed,
    required this.tooltip,
    required this.filled,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final circle = Material(
      color: filled ? ChordSyncColors.surfaceAlt : ChordSyncColors.surface,
      shape: CircleBorder(
        side: filled
            ? BorderSide.none
            : BorderSide(color: ChordSyncColors.cardEdge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(width: 44, height: 44, child: Center(child: child)),
      ),
    );
    return tooltip == null ? circle : Tooltip(message: tooltip!, child: circle);
  }
}
