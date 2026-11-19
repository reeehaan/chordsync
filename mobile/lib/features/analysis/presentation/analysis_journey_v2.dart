import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/motion.dart';
import '../../practice_timeline/data/song_identity.dart';
import 'audio_import_controller.dart';

/// How long the ring and bar take to glide to a new value.
const _glide = Duration(milliseconds: 700);

/// The four things that happen to a song, in order.
enum AnalysisStage {
  upload('Upload', 'Uploading your song'),
  queue('Queue', 'Waiting in line'),
  chords('Chords', 'Finding the chords'),
  sheet('Sheet', 'Preparing your sheet');

  const AnalysisStage(this.label, this.headline);

  /// The short name under the stage bar.
  final String label;

  /// The large line while this stage runs.
  final String headline;

  /// The stage for an import phase; null for phases with no stage.
  static AnalysisStage? of(AudioImportPhase phase) => switch (phase) {
    AudioImportPhase.uploading ||
    AudioImportPhase.finishingUpload => AnalysisStage.upload,
    AudioImportPhase.queued => AnalysisStage.queue,
    AudioImportPhase.processing => AnalysisStage.chords,
    AudioImportPhase.preparing => AnalysisStage.sheet,
    _ => null,
  };
}

/// The redesigned progress screen, driven by the import controller. Drop-in
/// for `AnalysisJourney`: same arguments.
class AnalysisJourneyV2 extends StatelessWidget {
  const AnalysisJourneyV2({
    super.key,
    required this.controller,
    required this.onCancel,
    this.onBack,
  });

  final AudioImportController controller;
  final VoidCallback onCancel;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final identity = SongIdentity.fromFileName(
          controller.filename ?? 'Your song',
        );
        final stage =
            AnalysisStage.of(controller.phase) ?? AnalysisStage.upload;
        return AnalysisProgressView(
          stage: stage,
          stageProgress: controller.phase == AudioImportPhase.uploading
              ? controller.uploadProgress
              : null,
          title: identity.title,
          artist: identity.artist,
          onBack: onBack,
          onCancel: onCancel,
        );
      },
    );
  }
}

/// While a song is analysed: the spinning record, the song, which step it is
/// on, and the four-part stage bar. Nothing else.
class AnalysisProgressView extends StatefulWidget {
  const AnalysisProgressView({
    super.key,
    required this.stage,
    required this.title,
    required this.onCancel,
    this.stageProgress,
    this.artist,
    this.onBack,
  });

  final AnalysisStage stage;

  /// How far the current stage is, 0 to 1, when that is known (only the
  /// upload reports it). Null shows the stage as running.
  final double? stageProgress;
  final String title;
  final String? artist;
  final VoidCallback onCancel;
  final VoidCallback? onBack;

  @override
  State<AnalysisProgressView> createState() => _AnalysisProgressViewState();
}

class _AnalysisProgressViewState extends State<AnalysisProgressView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ChordSyncMotion.reduced(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stage = widget.stage;
    final partial = widget.stageProgress;
    // The ring shows the steps behind plus how far into this one, when known.
    final overall =
        (stage.index + (partial ?? 0.5)) / AnalysisStage.values.length;
    return _StageLayout(
      onBack: widget.onBack,
      ring: _ProgressRecord(
        progress: overall,
        spin: _spin,
        done: false,
        centre: partial == null
            ? Icon(Icons.music_note, color: ChordSyncColors.brandDark)
            : TweenAnimationBuilder<double>(
                tween: Tween(end: partial),
                duration: ChordSyncMotion.of(context, _glide),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => Text(
                  '${(value * 100).round()}%',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: ChordSyncColors.brandDark,
                  ),
                ),
              ),
      ),
      title: widget.title,
      artist: widget.artist,
      eyebrow: 'STEP ${stage.index + 1} OF ${AnalysisStage.values.length}',
      eyebrowColor: ChordSyncColors.brandAccent,
      headline: stage.headline,
      bar: StageBar(current: stage, currentProgress: partial),
      liveLabel:
          '${stage.headline}. Step ${stage.index + 1} of ${AnalysisStage.values.length}.',
      footer: Column(
        children: [
          Text(
            "You can leave this screen. We'll tell you when it's ready.",
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: ChordSyncColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('cancelAnalysisButton'),
            onPressed: widget.onCancel,
            icon: const Icon(Icons.close),
            label: const Text('Stop analysis'),
          ),
        ],
      ),
    );
  }
}

/// After the analysis: the record with a tick, the song, and Start practice.
class AnalysisReadyView extends StatelessWidget {
  const AnalysisReadyView({
    super.key,
    required this.title,
    required this.onStart,
    this.artist,
    this.onChooseAnother,
    this.onBack,
  });

  final String title;
  final String? artist;
  final VoidCallback onStart;
  final VoidCallback? onChooseAnother;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return _StageLayout(
      onBack: onBack,
      ring: _ProgressRecord(
        progress: 1,
        spin: null,
        done: true,
        centre: Icon(Icons.check, size: 30, color: ChordSyncColors.brand),
      ),
      title: title,
      artist: artist,
      eyebrow: 'READY',
      eyebrowColor: ChordSyncColors.brand,
      headline: 'Your practice sheet is ready',
      bar: const StageBar(current: null),
      liveLabel: 'Your practice sheet is ready.',
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            key: const ValueKey('startPracticeButton'),
            onPressed: onStart,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start practice'),
          ),
          if (onChooseAnother != null)
            TextButton(
              onPressed: onChooseAnother,
              child: const Text('Choose another file'),
            ),
        ],
      ),
    );
  }
}

/// The shared page: back link, the record in the middle with the song and
/// stage under it, and the footer at the bottom.
class _StageLayout extends StatelessWidget {
  const _StageLayout({
    required this.ring,
    required this.title,
    required this.eyebrow,
    required this.eyebrowColor,
    required this.headline,
    required this.bar,
    required this.footer,
    required this.liveLabel,
    this.artist,
    this.onBack,
  });

  final Widget ring;
  final String title;
  final String? artist;
  final String eyebrow;
  final Color eyebrowColor;
  final String headline;
  final Widget bar;
  final Widget footer;
  final String liveLabel;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8, top: 4),
            child: onBack == null
                ? const SizedBox(height: 44)
                : TextButton.icon(
                    key: const ValueKey('analysisBackButton'),
                    onPressed: onBack,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    icon: const Icon(Icons.arrow_back_ios_new, size: 16),
                    label: const Text('Library'),
                  ),
          ),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(child: ring),
                    const SizedBox(height: 20),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (artist != null)
                      Text(
                        artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          color: ChordSyncColors.textSecondary,
                        ),
                      ),
                    const SizedBox(height: 28),
                    Semantics(
                      liveRegion: true,
                      label: liveLabel,
                      child: ExcludeSemantics(
                        child: Column(
                          children: [
                            Text(
                              eyebrow,
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1,
                                color: eyebrowColor,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              headline,
                              key: const ValueKey('analysisJourneyLabel'),
                              textAlign: TextAlign.center,
                              style: textTheme.headlineSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    bar,
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: footer,
            ),
          ),
        ),
      ],
    );
  }
}

/// Four segments with their names. Steps before [current] are filled, the
/// current one fills as it goes, the rest wait. With no [current] every step
/// is done.
class StageBar extends StatelessWidget {
  const StageBar({super.key, required this.current, this.currentProgress});

  final AnalysisStage? current;
  final double? currentProgress;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    return Row(
      children: [
        for (final stage in AnalysisStage.values) ...[
          if (stage.index > 0) const SizedBox(width: 6),
          Expanded(
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: SizedBox(height: 6, child: _segment(context, stage)),
                ),
                const SizedBox(height: 8),
                Text(
                  stage.label,
                  style: labelStyle?.copyWith(
                    fontFamily: ChordSyncTypography.bodyFamily,
                    fontWeight: stage == current
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: stage == current
                        ? ChordSyncColors.textPrimary
                        : ChordSyncColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _segment(BuildContext context, AnalysisStage stage) {
    final now = current;
    if (now == null || stage.index < now.index) {
      return ColoredBox(color: ChordSyncColors.brand);
    }
    if (stage == now) {
      final known = currentProgress;
      if (known == null) {
        return LinearProgressIndicator(
          minHeight: 6,
          backgroundColor: ChordSyncColors.border,
          color: ChordSyncColors.brandAccent,
        );
      }
      return TweenAnimationBuilder<double>(
        tween: Tween(end: known),
        duration: ChordSyncMotion.of(context, _glide),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => LinearProgressIndicator(
          value: value,
          minHeight: 6,
          backgroundColor: ChordSyncColors.border,
          color: ChordSyncColors.brandAccent,
        ),
      );
    }
    return ColoredBox(color: ChordSyncColors.border);
  }
}

/// The espresso record inside a progress ring.
class _ProgressRecord extends StatelessWidget {
  const _ProgressRecord({
    required this.progress,
    required this.spin,
    required this.done,
    required this.centre,
  });

  final double progress;
  final Animation<double>? spin;
  final bool done;
  final Widget centre;

  static const _size = 186.0;
  static const _disc = 141.0;

  @override
  Widget build(BuildContext context) {
    final disc = Container(
      width: _disc,
      height: _disc,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ChordSyncColors.brandDark,
        boxShadow: const [
          BoxShadow(
            color: Color(0x382B201B),
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (final size in [118.0, 98.0, 77.0])
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0x2EEAD9C3)),
              ),
            ),
        ],
      ),
    );
    return SizedBox(
      width: _size,
      height: _size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // The ring glides to each new value instead of jumping.
          TweenAnimationBuilder<double>(
            tween: Tween(end: progress),
            duration: ChordSyncMotion.of(context, _glide),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => CustomPaint(
              size: const Size.square(_size),
              painter: _RingPainter(
                progress: value,
                track: ChordSyncColors.border,
                fill: done
                    ? ChordSyncColors.brand
                    : ChordSyncColors.brandAccent,
                background: ChordSyncColors.background,
                showHead: !done,
              ),
            ),
          ),
          if (spin == null)
            disc
          else
            RotationTransition(turns: spin!, child: disc),
          Container(
            width: 58,
            height: 58,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? ChordSyncColors.surfaceAlt
                  : ChordSyncColors.brandAccent,
            ),
            child: centre,
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.track,
    required this.fill,
    required this.background,
    required this.showHead,
  });

  final double progress;
  final Color track;
  final Color fill;
  final Color background;
  final bool showHead;

  static const _stroke = 6.5;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width / 2 - _stroke / 2;
    final rect = Rect.fromCircle(center: centre, radius: radius);
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = track,
    );
    final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = fill,
    );
    if (showHead && progress > 0) {
      final angle = -math.pi / 2 + sweep;
      final head = centre + Offset(math.cos(angle), math.sin(angle)) * radius;
      canvas.drawCircle(head, 8, Paint()..color = background);
      canvas.drawCircle(head, 5.5, Paint()..color = fill);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.fill != fill ||
      old.track != track ||
      old.showHead != showHead;
}
