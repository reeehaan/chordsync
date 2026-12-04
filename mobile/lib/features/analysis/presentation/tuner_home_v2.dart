import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../../../design_system/motion.dart';
import '../../../design_system/pressable_scale.dart';
import '../../tuner/domain/tuning.dart';

export '../../tuner/domain/tuning.dart'
    show GuitarString, TunerInstrument, TunerReading;

/// The sage green of an in-tune string. Kept to the tuner so the app's blue
/// "success" colour stays as it is elsewhere.
Color get tunerInTune =>
    ChordSyncColors.dark ? const Color(0xFF9CC48A) : const Color(0xFF5B8A4E);

/// The redesigned Tuner tab: a guitar headstock with a button for each
/// string, a sharp/flat scale above it, and the note being tuned.
///
/// The tuner draws whatever [reading] it is given; listening to the
/// microphone is up to the caller. With no reading it waits, inviting the
/// person to tap to tune.
class TunerHomeV2 extends StatefulWidget {
  const TunerHomeV2({
    super.key,
    this.reading,
    this.listening = false,
    this.onTapToTune,
    this.onStringSelected,
    this.onInstrumentChanged,
    this.tunedStrings = const {},
    this.micDenied = false,
    this.selectedString,
    this.onStop,
  });

  final TunerReading? reading;

  /// Turns the microphone off. While listening, a "Stop tuning" button shows
  /// when this is given.
  final VoidCallback? onStop;

  /// The string picked by the caller. When it changes (to null, say, after a
  /// fresh start), the tuner follows it.
  final GuitarString? selectedString;

  /// True while the microphone is on.
  final bool listening;

  /// Starts listening. The "Tap to tune" button shows only when given.
  final VoidCallback? onTapToTune;

  /// Called when the person picks a string to tune.
  final ValueChanged<GuitarString>? onStringSelected;

  /// Called when the person switches between acoustic and electric.
  final ValueChanged<TunerInstrument>? onInstrumentChanged;

  /// Strings already brought in tune this session; each gets a small dot.
  final Set<GuitarString> tunedStrings;

  /// True when the person turned down microphone access: the tuner explains
  /// how to turn it back on instead of waiting for a note.
  final bool micDenied;

  @override
  State<TunerHomeV2> createState() => _TunerHomeV2State();
}

class _TunerHomeV2State extends State<TunerHomeV2> {
  late GuitarString? _picked = widget.selectedString;
  TunerInstrument _instrument = TunerInstrument.acoustic;

  @override
  void didUpdateWidget(TunerHomeV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedString != oldWidget.selectedString) {
      _picked = widget.selectedString;
    }
  }

  /// The string the tuner is on: the one heard, else the one picked.
  GuitarString? get _string => widget.reading?.string ?? _picked;

  void _pick(GuitarString string) {
    Haptics.selection();
    setState(() => _picked = string);
    widget.onStringSelected?.call(string);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: _Header(
              instrument: _instrument,
              onInstrument: (value) {
                Haptics.selection();
                setState(() => _instrument = value);
                widget.onInstrumentChanged?.call(value);
              },
            ),
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: _Stage.width,
                  height: _Stage.height,
                  child: _Stage(
                    reading: widget.reading,
                    string: _string,
                    listening: widget.listening,
                    micDenied: widget.micDenied,
                    tuned: widget.tunedStrings,
                    onTapToTune: widget.onTapToTune,
                    onStop: widget.onStop,
                    onPick: _pick,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.instrument, required this.onInstrument});

  final TunerInstrument instrument;
  final ValueChanged<TunerInstrument> onInstrument;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodyMedium?.copyWith(
      color: ChordSyncColors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text('Tuner', style: textTheme.displayMedium),
              ),
            ),
            _InstrumentSwitch(value: instrument, onChanged: onInstrument),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Text('Standard · E A D G B E', style: muted),
            Icon(
              Icons.expand_more_rounded,
              size: 18,
              color: ChordSyncColors.textSecondary,
            ),
            const Spacer(),
            Text(
              'A4 = 440 Hz',
              style: textTheme.labelSmall?.copyWith(
                fontFamily: ChordSyncTypography.bodyFamily,
                color: ChordSyncColors.textSecondary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _InstrumentSwitch extends StatelessWidget {
  const _InstrumentSwitch({required this.value, required this.onChanged});

  final TunerInstrument value;
  final ValueChanged<TunerInstrument> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(TunerInstrument choice, IconData icon, String label) {
      final on = value == choice;
      final color = on
          ? ChordSyncColors.brandAccent
          : ChordSyncColors.textSecondary;
      return Semantics(
        button: true,
        selected: on,
        label: label,
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(choice),
            child: AnimatedContainer(
              duration: ChordSyncMotion.of(context, ChordSyncMotion.quick),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: on ? ChordSyncColors.surfaceAlt : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: ChordSyncColors.textPrimary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option(
            TunerInstrument.acoustic,
            Icons.music_note_rounded,
            'Acoustic',
          ),
          option(TunerInstrument.electric, Icons.bolt_rounded, 'Electric'),
        ],
      ),
    );
  }
}

/// Everything below the header, laid out on a fixed 402 × 630 stage that is
/// scaled to fit the screen.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.reading,
    required this.string,
    required this.listening,
    required this.micDenied,
    required this.tuned,
    required this.onTapToTune,
    required this.onStop,
    required this.onPick,
  });

  final TunerReading? reading;
  final GuitarString? string;
  final bool listening;
  final bool micDenied;
  final Set<GuitarString> tuned;
  final VoidCallback? onTapToTune;
  final VoidCallback? onStop;
  final ValueChanged<GuitarString> onPick;

  static const width = 402.0;
  static const height = 630.0;

  static const _centreX = width / 2;
  static const _scaleY = 96.0;
  static const _noteY = 160.0;
  static const _headX = 81.0;
  static const _headY = 190.0;

  /// Where each string's button sits: D A E on the left, G B E on the right.
  static const _buttons = {
    GuitarString.d: Offset(42, 274),
    GuitarString.a: Offset(42, 340),
    GuitarString.lowE: Offset(42, 406),
    GuitarString.g: Offset(360, 274),
    GuitarString.b: Offset(360, 340),
    GuitarString.highE: Offset(360, 406),
  };

  @override
  Widget build(BuildContext context) {
    final heard = reading;
    final inTune = heard?.inTune ?? false;
    final accent = inTune ? tunerInTune : ChordSyncColors.brandAccent;
    final picked = string;
    final motion = ChordSyncMotion.of(context, ChordSyncMotion.standard);
    final cents = (heard?.cents ?? 0).clamp(-50.0, 50.0);
    final pitchX = _centreX + cents / 50 * 160;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // The sharp/flat scale.
        Positioned(
          left: 24,
          right: 24,
          top: _scaleY - 30,
          height: 60,
          child: const _CentsScale(),
        ),
        if (picked != null) ...[
          // The line from the scale down to the headstock.
          Positioned(
            left: _centreX - 1,
            top: _scaleY,
            width: 2,
            height: _headY + 22 - _scaleY,
            child: ColoredBox(
              color: (inTune ? tunerInTune : ChordSyncColors.textSecondary)
                  .withValues(alpha: inTune ? 1 : 0.5),
            ),
          ),
          // The target: where the pitch has to land.
          Positioned(
            left: _centreX - 24,
            top: _scaleY - 24,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChordSyncColors.background,
                border: Border.all(
                  width: 2,
                  color: inTune ? tunerInTune : ChordSyncColors.textPrimary,
                ),
              ),
            ),
          ),
        ],
        // The headstock.
        Positioned(
          left: _headX,
          top: _headY,
          child: CustomPaint(
            size: HeadstockPainter.size,
            painter: HeadstockPainter(
              highlighted: picked?.index,
              highlight: accent,
            ),
          ),
        ),
        // The neck fades into the page.
        Positioned(
          left: _headX + 40,
          right: width - _headX - 200,
          top: height - 110,
          height: 110,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  ChordSyncColors.background.withValues(alpha: 0),
                  ChordSyncColors.background,
                ],
              ),
            ),
          ),
        ),
        // The string's pin on the nut.
        if (picked != null)
          Positioned(
            left: _headX + 70 + (picked.index + 0.5) * 100 / 6 - 18,
            top: _headY + 300 - 46,
            child: _Pin(
              label: picked.note,
              background: inTune ? tunerInTune : ChordSyncColors.brandDark,
              foreground: inTune ? Colors.white : const Color(0xFFF5E1D2),
            ),
          ),
        // A button for each string.
        for (final entry in _buttons.entries)
          Positioned(
            left: entry.value.dx - 24,
            top: entry.value.dy - 24,
            child: _StringButton(
              string: entry.key,
              selected: entry.key == picked,
              inTune: entry.key == picked && inTune,
              tuned: tuned.contains(entry.key),
              onTap: () => onPick(entry.key),
            ),
          ),
        // The note being tuned, on the line.
        if (picked != null)
          Positioned(
            left: _centreX - 26,
            top: _noteY - 26,
            child: _NoteBubble(string: picked, inTune: inTune),
          ),
        // How far off the pitch is.
        if (heard != null)
          AnimatedPositioned(
            duration: motion,
            curve: ChordSyncMotion.enter,
            left: pitchX - 26,
            top: _scaleY - 26,
            child: _PitchBubble(cents: heard.cents, inTune: inTune),
          ),
        // What to do next.
        if (micDenied)
          Positioned(
            left: 0,
            right: 0,
            top: picked == null ? _scaleY - 22 : 22,
            child: Center(
              child: _StatusChip.plain(
                icon: Icons.mic_off_rounded,
                text: 'Allow mic in Settings',
              ),
            ),
          )
        else if (picked == null)
          Positioned(
            left: 0,
            right: 0,
            top: _scaleY - 22,
            child: Center(
              child: listening
                  ? _StatusChip.plain(
                      icon: Icons.graphic_eq_rounded,
                      text: 'Listening… play a string',
                    )
                  : _TapToTune(onTap: onTapToTune),
            ),
          )
        else
          Positioned(
            left: 0,
            right: 0,
            top: 22,
            child: Center(
              child: heard == null
                  ? _StatusChip.plain(
                      icon: Icons.music_note_rounded,
                      text: 'Play the ${picked.note} string',
                    )
                  : inTune
                  ? _StatusChip.inTune()
                  : _StatusChip.plain(
                      icon: heard.cents < 0
                          ? Icons.north_rounded
                          : Icons.south_rounded,
                      text: heard.cents < 0
                          ? 'Tune up · a little tighter'
                          : 'Tune down · a little looser',
                    ),
            ),
          ),
        // A way out while the mic is on, over the faded neck.
        if (onStop != null)
          Positioned(
            left: 0,
            right: 0,
            top: height - 64,
            child: Center(
              child: AnimatedSwitcher(
                duration: motion,
                switchInCurve: ChordSyncMotion.enter,
                switchOutCurve: ChordSyncMotion.exit,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: animation.drive(
                      Tween(begin: const Offset(0, 0.4), end: Offset.zero),
                    ),
                    child: child,
                  ),
                ),
                child: listening
                    ? _StopTuning(onTap: onStop!)
                    : const SizedBox(key: ValueKey('notListening')),
              ),
            ),
          ),
      ],
    );
  }
}

class _StopTuning extends StatelessWidget {
  const _StopTuning({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Stop tuning',
      child: ExcludeSemantics(
        child: PressableScale(
          child: GestureDetector(
            onTap: () {
              Haptics.light();
              onTap();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: BoxDecoration(
                color: ChordSyncColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: ChordSyncColors.cardEdge),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.stop_rounded,
                    size: 20,
                    color: ChordSyncColors.error,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Stop tuning',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: ChordSyncColors.textPrimary,
                    ),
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

class _CentsScale extends StatelessWidget {
  const _CentsScale();

  @override
  Widget build(BuildContext context) {
    final muted = ChordSyncColors.textSecondary;
    return ExcludeSemantics(
      child: Stack(
        children: [
          for (var k = -5; k <= 5; k++)
            Positioned(
              left: 177 + k * 32 - 1,
              top: 30 - (k == 0 ? 14 : (k.abs() == 5 ? 9 : 5)),
              child: Container(
                width: 2,
                height: k == 0 ? 28 : (k.abs() == 5 ? 18 : 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(1),
                  color: k == 0
                      ? ChordSyncColors.textPrimary.withValues(alpha: 0.9)
                      : muted.withValues(alpha: 0.45),
                ),
              ),
            ),
          Positioned(
            left: 0,
            top: 16,
            child: Text('♭', style: TextStyle(fontSize: 20, color: muted)),
          ),
          Positioned(
            right: 0,
            top: 16,
            child: Text('♯', style: TextStyle(fontSize: 20, color: muted)),
          ),
        ],
      ),
    );
  }
}

class _StringButton extends StatelessWidget {
  const _StringButton({
    required this.string,
    required this.selected,
    required this.inTune,
    required this.tuned,
    required this.onTap,
  });

  final GuitarString string;
  final bool selected;
  final bool inTune;
  final bool tuned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final background = inTune
        ? tunerInTune
        : selected
        ? ChordSyncColors.brandDark
        : ChordSyncColors.surface;
    final foreground = inTune
        ? Colors.white
        : selected
        ? const Color(0xFFF5E1D2)
        : ChordSyncColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label: '${string.note} string${tuned ? ', in tune' : ''}',
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: ChordSyncMotion.of(context, ChordSyncMotion.quick),
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: background,
                    border: selected || inTune
                        ? null
                        : Border.all(color: ChordSyncColors.cardEdge),
                    boxShadow: selected || inTune
                        ? [
                            BoxShadow(
                              color:
                                  (inTune
                                          ? tunerInTune
                                          : ChordSyncColors.brandDark)
                                      .withValues(alpha: 0.32),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    string.note,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
                if (tuned && !inTune)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tunerInTune,
                        border: Border.all(
                          color: ChordSyncColors.background,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoteBubble extends StatelessWidget {
  const _NoteBubble({required this.string, required this.inTune});

  final GuitarString string;
  final bool inTune;

  @override
  Widget build(BuildContext context) {
    final color = inTune ? Colors.white : ChordSyncColors.textPrimary;
    return Semantics(
      label: 'Tuning ${string.note}${string.octave}',
      child: ExcludeSemantics(
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: inTune ? tunerInTune : ChordSyncColors.surface,
            border: inTune ? null : Border.all(color: ChordSyncColors.cardEdge),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: string.note,
                  style: TextStyle(
                    fontFamily: ChordSyncTypography.bodyFamily,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                TextSpan(
                  text: string.octave,
                  style: TextStyle(
                    fontFamily: ChordSyncTypography.bodyFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PitchBubble extends StatelessWidget {
  const _PitchBubble({required this.cents, required this.inTune});

  final double cents;
  final bool inTune;

  @override
  Widget build(BuildContext context) {
    final rounded = cents.round();
    return Semantics(
      liveRegion: true,
      label: inTune
          ? 'In tune'
          : '${rounded.abs()} cents ${rounded < 0 ? 'flat' : 'sharp'}',
      child: ExcludeSemantics(
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: inTune ? tunerInTune : ChordSyncColors.background,
            border: inTune
                ? null
                : Border.all(color: ChordSyncColors.brandAccent, width: 2.5),
            boxShadow: inTune
                ? [
                    BoxShadow(
                      color: tunerInTune.withValues(alpha: 0.45),
                      blurRadius: 18,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: inTune
              ? const Icon(Icons.check_rounded, color: Colors.white, size: 28)
              : Text(
                  '${rounded > 0 ? '+' : '−'}${rounded.abs()}',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: 15,
                    color: ChordSyncColors.brandAccent,
                  ),
                ),
        ),
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: background,
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
          CustomPaint(
            size: const Size(10, 7),
            painter: _TrianglePainter(background),
          ),
        ],
      ),
    );
  }
}

class _TrianglePainter extends CustomPainter {
  _TrianglePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_TrianglePainter old) => old.color != color;
}

class _TapToTune extends StatelessWidget {
  const _TapToTune({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Tap to tune',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap == null
              ? null
              : () {
                  Haptics.light();
                  onTap!();
                },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: ChordSyncColors.brandAccent,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.mic_rounded,
                  size: 18,
                  color: Color(0xFF181210),
                ),
                const SizedBox(width: 8),
                Text(
                  'Tap to tune',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: const Color(0xFF181210),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.text,
    required this.iconColor,
    required this.textColor,
    required this.background,
    required this.border,
  });

  factory _StatusChip.plain({required IconData icon, required String text}) =>
      _StatusChip(
        icon: icon,
        text: text,
        iconColor: ChordSyncColors.brandAccent,
        textColor: ChordSyncColors.textPrimary,
        background: ChordSyncColors.surface,
        border: ChordSyncColors.cardEdge,
      );

  factory _StatusChip.inTune() => _StatusChip(
    icon: Icons.check_circle_rounded,
    text: 'In tune',
    iconColor: tunerInTune,
    textColor: tunerInTune,
    background: tunerInTune.withValues(alpha: 0.12),
    border: tunerInTune.withValues(alpha: 0.4),
  );

  final IconData icon;
  final String text;
  final Color iconColor;
  final Color textColor;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 8),
          Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: textColor),
          ),
        ],
      ),
    );
  }
}

/// A guitar headstock seen from the front: wood with a cream edge, chrome
/// pegs and posts, the nut, and the strings running onto the fretboard.
class HeadstockPainter extends CustomPainter {
  HeadstockPainter({this.highlighted, required this.highlight});

  /// The string drawn in [highlight], low E = 0; none when null.
  final int? highlighted;
  final Color highlight;

  static const size = Size(240, 440);

  // Post centres, in drawing units: left side top to bottom, then right.
  static const _posts = [
    Offset(58, 95),
    Offset(58, 150),
    Offset(58, 205),
    Offset(142, 95),
    Offset(142, 150),
    Offset(142, 205),
  ];

  /// Which post each string winds onto (low E on the bottom left).
  static const _postOf = [2, 1, 0, 3, 4, 5];

  static double _nutX(int string) => 50 + (string + 0.5) * 100 / 6;

  static const _chrome = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFFF4F1EC),
      Color(0xFFB9B3AA),
      Color(0xFF7E776D),
      Color(0xFFE6E1D9),
    ],
    stops: [0, 0.45, 0.55, 1],
  );

  @override
  void paint(Canvas canvas, Size canvasSize) {
    canvas.save();
    canvas.translate(20, 0);

    // Pegs, behind the wood.
    for (final post in _posts) {
      final left = post.dx < 100;
      final peg = RRect.fromRectAndRadius(
        Rect.fromLTWH(left ? -16 : 182, post.dy - 14, 34, 28),
        const Radius.circular(11),
      );
      canvas.drawRRect(
        peg,
        Paint()..shader = _chrome.createShader(peg.outerRect),
      );
      canvas.drawRect(
        Rect.fromLTWH(left ? 14 : 174, post.dy - 3, 12, 6),
        Paint()..color = const Color(0xFF9C958B),
      );
    }

    // The headstock.
    final body = Path()
      ..moveTo(18, 62)
      ..cubicTo(40, 40, 70, 22, 100, 22)
      ..cubicTo(130, 22, 160, 40, 182, 62)
      ..lineTo(188, 74)
      ..cubicTo(180, 80, 178, 88, 180, 96)
      ..lineTo(172, 250)
      ..cubicTo(168, 272, 150, 284, 150, 300)
      ..lineTo(50, 300)
      ..cubicTo(50, 284, 32, 272, 28, 250)
      ..lineTo(20, 96)
      ..cubicTo(22, 88, 20, 80, 12, 74)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF9A4A24), Color(0xFF7A3416), Color(0xFF55220E)],
          stops: [0, 0.55, 1],
        ).createShader(body.getBounds()),
    );
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFFF1E3CC),
    );

    // Truss-rod cover.
    final truss = Path()
      ..moveTo(88, 226)
      ..quadraticBezierTo(100, 206, 112, 226)
      ..lineTo(108, 268)
      ..quadraticBezierTo(100, 278, 92, 268)
      ..close();
    canvas.drawPath(truss, Paint()..color = const Color(0xFF22140D));
    canvas.drawCircle(
      const Offset(100, 262),
      2,
      Paint()..color = const Color(0xFFB9AE9C),
    );

    // Fretboard and frets.
    const board = Rect.fromLTWH(50, 303, 100, 137);
    canvas.drawRect(
      board,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2E1B12), Color(0xFF1E120C)],
        ).createShader(board),
    );
    for (final y in [348.0, 392.0, 436.0]) {
      canvas.drawRect(
        Rect.fromLTWH(50, y, 100, 2),
        Paint()..color = const Color(0xFFBDB2A0),
      );
    }

    // Strings: from each post to the nut, then down the neck.
    for (var string = 0; string < 6; string++) {
      final on = string == highlighted;
      final width = 2.2 - string * 0.22 + (on ? 0.8 : 0);
      final paint = Paint()
        ..strokeWidth = width
        ..color = on ? highlight : const Color(0xFFD9D0C2);
      final nut = Offset(_nutX(string), 300);
      canvas.drawLine(nut, _posts[_postOf[string]], paint);
      canvas.drawLine(nut, Offset(nut.dx, 440), paint);
    }

    // The nut.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(48, 296, 104, 7),
        const Radius.circular(1.5),
      ),
      Paint()..color = const Color(0xFFEFE4D0),
    );

    // Posts on top.
    for (final post in _posts) {
      final rect = Rect.fromCircle(center: post, radius: 8);
      canvas.drawCircle(post, 8, Paint()..shader = _chrome.createShader(rect));
      canvas.drawCircle(
        post,
        8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFF6F685E),
      );
      canvas.drawCircle(post, 3, Paint()..color = const Color(0xFF8C857B));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(HeadstockPainter old) =>
      old.highlighted != highlighted || old.highlight != highlight;
}
