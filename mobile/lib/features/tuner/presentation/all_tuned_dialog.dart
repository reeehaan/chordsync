import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../../../design_system/motion.dart';
import '../../analysis/presentation/tuner_home_v2.dart';

/// What the person chose in the "All strings in tune" dialog.
enum AllTunedChoice { practise, tuneAgain }

/// Celebrates a fully tuned guitar and offers to go and practise.
///
/// The card springs in, a green check pops with a ring of light around it,
/// and the six strings tick off one after another. With Reduce Motion on it
/// all simply appears.
Future<AllTunedChoice> showAllTunedDialog(BuildContext context) async {
  final reduced = ChordSyncMotion.reduced(context);
  final choice = await showGeneralDialog<AllTunedChoice>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'All strings in tune',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: reduced ? Duration.zero : ChordSyncMotion.emphasized,
    pageBuilder: (_, _, _) => const AllTunedDialog(),
    transitionBuilder: (context, animation, _, child) {
      final fade = CurvedAnimation(
        parent: animation,
        curve: ChordSyncMotion.enter,
        reverseCurve: ChordSyncMotion.exit,
      );
      final scale = CurvedAnimation(
        parent: animation,
        curve: ChordSyncMotion.spring,
        reverseCurve: ChordSyncMotion.exit,
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: Tween(begin: 0.86, end: 1.0).animate(scale),
          child: child,
        ),
      );
    },
  );
  return choice ?? AllTunedChoice.tuneAgain;
}

class AllTunedDialog extends StatefulWidget {
  const AllTunedDialog({super.key});

  @override
  State<AllTunedDialog> createState() => _AllTunedDialogState();
}

class _AllTunedDialogState extends State<AllTunedDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _celebrate = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    Haptics.success();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ChordSyncMotion.reduced(context)) {
      _celebrate.value = 1;
    } else if (!_celebrate.isAnimating && _celebrate.value == 0) {
      _celebrate.forward();
    }
  }

  @override
  void dispose() {
    _celebrate.dispose();
    super.dispose();
  }

  /// A slice of the celebration from [start] to [end] (0..1), eased.
  Animation<double> _part(double start, double end, Curve curve) =>
      CurvedAnimation(
        parent: _celebrate,
        curve: Interval(start, end, curve: curve),
      );

  void _close(AllTunedChoice choice) {
    if (choice == AllTunedChoice.practise) Haptics.light();
    Navigator.of(context).pop(choice);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme.apply(
      bodyColor: ChordSyncColors.textPrimary,
      displayColor: ChordSyncColors.textPrimary,
    );
    final words = _part(0.25, 0.65, ChordSyncMotion.enter);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Material(
          color: ChordSyncColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CheckBadge(
                    pop: _part(0, 0.4, ChordSyncMotion.spring),
                    ring: _part(0.12, 0.8, Curves.easeOut),
                  ),
                  const SizedBox(height: 18),
                  _Rise(
                    animation: words,
                    child: Semantics(
                      header: true,
                      child: Text(
                        'All strings in tune',
                        textAlign: TextAlign.center,
                        style: textTheme.headlineSmall?.copyWith(
                          fontFamily: ChordSyncTypography.displayFamily,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _Rise(
                    animation: words,
                    child: Text(
                      "Your guitar sounds great. Let's start practising.",
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: ChordSyncColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final string in GuitarString.values)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: _StringTick(
                              string: string,
                              pop: _part(
                                0.4 + string.index * 0.07,
                                0.7 + string.index * 0.05,
                                ChordSyncMotion.spring,
                              ),
                              fade: _part(
                                0.4 + string.index * 0.07,
                                0.55 + string.index * 0.07,
                                Curves.linear,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => _close(AllTunedChoice.practise),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: const StadiumBorder(),
                      backgroundColor: ChordSyncColors.brandDark,
                      foregroundColor: const Color(0xFFF5E1D2),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 22),
                    label: const Text('Start practising'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () => _close(AllTunedChoice.tuneAgain),
                    style: TextButton.styleFrom(
                      foregroundColor: ChordSyncColors.textSecondary,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: const Text('Tune again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The green check, popping in with a ring of light spreading out behind it.
class _CheckBadge extends StatelessWidget {
  const _CheckBadge({required this.pop, required this.ring});

  final Animation<double> pop;
  final Animation<double> ring;

  @override
  Widget build(BuildContext context) {
    final green = tunerInTune;
    return SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: ring,
            builder: (_, _) {
              final t = ring.value;
              // Grows out and fades; gone once the celebration ends.
              return Container(
                width: 72 + 24 * t,
                height: 72 + 24 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: green.withValues(alpha: 0.5 * (1 - t)),
                    width: 3,
                  ),
                ),
              );
            },
          ),
          ScaleTransition(
            scale: pop,
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: green,
                boxShadow: [
                  BoxShadow(
                    color: green.withValues(alpha: 0.4),
                    blurRadius: 20,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Colors.white,
                size: 40,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One string's note with a small green tick, popping in on its turn.
class _StringTick extends StatelessWidget {
  const _StringTick({
    required this.string,
    required this.pop,
    required this.fade,
  });

  final GuitarString string;

  /// Springs past full size and settles; drives the scale.
  final Animation<double> pop;

  /// Stays within 0..1; drives the opacity.
  final Animation<double> fade;

  @override
  Widget build(BuildContext context) {
    final green = tunerInTune;
    return FadeTransition(
      opacity: fade,
      child: ScaleTransition(
        scale: pop,
        child: SizedBox(
          width: 36,
          height: 40,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                bottom: 0,
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: green.withValues(alpha: 0.12),
                    border: Border.all(color: green.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    string.note,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: ChordSyncColors.textPrimary,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  width: 15,
                  height: 15,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: green,
                    border: Border.all(
                      color: ChordSyncColors.surface,
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 10,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fades its child in while lifting it a few points into place.
class _Rise extends StatelessWidget {
  const _Rise({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: animation.drive(
          Tween(begin: const Offset(0, 0.35), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}
