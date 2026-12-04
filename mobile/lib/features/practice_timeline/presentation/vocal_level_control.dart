import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../design_system/haptics.dart';
import '../../../design_system/motion.dart';
import 'practice_stage_colors.dart';

/// The vocal volume control on the practice screen: a small mic button that
/// grows upward into a tall bar. The bar fills from the bottom with how loud
/// the singing is; drag or tap on it to change that, tap anywhere else to
/// fold it away.
///
/// When the song's vocal tracks are not on the phone yet ([ready] false), a
/// tap asks for them ([onGetTracks]); a ring fills around the mic while they
/// download ([downloadProgress]) and the bar opens once they arrive.
class VocalLevelControl extends StatefulWidget {
  const VocalLevelControl({
    super.key,
    required this.level,
    required this.onChanged,
    this.onChangeEnd,
    this.ready = true,
    this.downloadProgress,
    this.onGetTracks,
  });

  /// Whether the vocal tracks are on the phone, so the level can be changed.
  final bool ready;

  /// How far the vocal tracks have downloaded (0 to 1), or null when no
  /// download is running.
  final double? downloadProgress;

  /// Starts downloading the vocal tracks.
  final VoidCallback? onGetTracks;

  /// 0 the vocals are muted, 1 they are as recorded.
  final double level;

  /// Called continuously while the level is dragged.
  final ValueChanged<double> onChanged;

  /// Called with the final level when the bar folds away after a change.
  final ValueChanged<double>? onChangeEnd;

  static const collapsedSize = 44.0;
  static const expandedWidth = 56.0;
  static const expandedHeight = 168.0;

  /// The open bar folds away by itself this long after the last touch.
  static const autoCollapseAfter = Duration(seconds: 3);

  @override
  State<VocalLevelControl> createState() => _VocalLevelControlState();
}

class _VocalLevelControlState extends State<VocalLevelControl> {
  bool _open = false;
  late double _levelWhenOpened = widget.level;

  /// The person tapped before the tracks were here: open once they arrive.
  bool _openWhenReady = false;

  bool get _downloading => widget.downloadProgress != null;

  Timer? _foldTimer;
  bool _dragging = false;

  void _restartFoldTimer() {
    _foldTimer?.cancel();
    if (!_open || _dragging) return;
    _foldTimer = Timer(VocalLevelControl.autoCollapseAfter, _close);
  }

  @override
  void didUpdateWidget(VocalLevelControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.ready && widget.ready && _openWhenReady) {
      _openWhenReady = false;
      _open = true;
      _levelWhenOpened = widget.level;
      _restartFoldTimer();
    } else if (oldWidget.downloadProgress != null &&
        !_downloading &&
        !widget.ready) {
      _openWhenReady = false; // The download failed; a new tap retries.
    }
  }

  void _tapButton() {
    if (widget.ready) return _toggle();
    if (_downloading || widget.onGetTracks == null) return;
    Haptics.light();
    _openWhenReady = true;
    widget.onGetTracks!();
  }

  void _toggle() {
    Haptics.light();
    setState(() {
      _open = !_open;
      if (_open) _levelWhenOpened = widget.level;
    });
    _restartFoldTimer();
    if (!_open) _reportEnd();
  }

  void _close() {
    if (!_open) return;
    _foldTimer?.cancel();
    setState(() => _open = false);
    _reportEnd();
  }

  @override
  void dispose() {
    _foldTimer?.cancel();
    // Leaving the screen with the bar open still keeps the new level.
    if (_open) _reportEnd();
    super.dispose();
  }

  void _reportEnd() {
    if (widget.level != _levelWhenOpened) {
      widget.onChangeEnd?.call(widget.level);
    }
  }

  /// Sets the level from a point on the bar: the top is full, the bottom is
  /// muted.
  void _setFrom(double dy) {
    _restartFoldTimer();
    final next = (1 - dy / VocalLevelControl.expandedHeight).clamp(0.0, 1.0);
    final rounded = (next * 100).round() / 100;
    if (rounded == widget.level) return;
    // A tick when the bar reaches either end.
    if ((rounded == 0 || rounded == 1) && rounded != widget.level) {
      Haptics.selection();
    }
    widget.onChanged(rounded);
  }

  void _step(double by) {
    _restartFoldTimer();
    widget.onChanged((widget.level + by).clamp(0.0, 1.0).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final motion = ChordSyncMotion.of(context, ChordSyncMotion.standard);
    final lowered = widget.level < 1;
    final percent = (widget.level * 100).round();
    final width = _open
        ? VocalLevelControl.expandedWidth
        : VocalLevelControl.collapsedSize;
    final height = _open
        ? VocalLevelControl.expandedHeight
        : VocalLevelControl.collapsedSize;

    return TapRegion(
      onTapOutside: (_) => _close(),
      child: Semantics(
        label: 'Vocal volume',
        value: '$percent%',
        slider: _open,
        button: !_open,
        expanded: _open,
        onTap: _open ? null : _tapButton,
        hint: widget.ready
            ? null
            : _downloading
            ? 'Downloading vocal tracks'
            : 'Double tap to download the vocal tracks',
        onIncrease: _open ? () => _step(0.1) : null,
        onDecrease: _open ? () => _step(-0.1) : null,
        increasedValue: '${((widget.level + 0.1).clamp(0, 1) * 100).round()}%',
        decreasedValue: '${((widget.level - 0.1).clamp(0, 1) * 100).round()}%',
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _open ? null : _tapButton,
            onTapUp: _open ? (d) => _setFrom(d.localPosition.dy) : null,
            onVerticalDragStart: _open
                ? (d) {
                    _dragging = true; // Never fold under a finger.
                    _foldTimer?.cancel();
                    _setFrom(d.localPosition.dy);
                  }
                : null,
            onVerticalDragUpdate: _open
                ? (d) => _setFrom(d.localPosition.dy)
                : null,
            onVerticalDragEnd: _open
                ? (_) {
                    _dragging = false;
                    _restartFoldTimer();
                  }
                : null,
            onVerticalDragCancel: _open
                ? () {
                    _dragging = false;
                    _restartFoldTimer();
                  }
                : null,
            child: AnimatedContainer(
              key: const ValueKey('vocalLevelControl'),
              duration: motion,
              curve: ChordSyncMotion.spring,
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: _open
                    ? PracticeStageColors.player.withValues(alpha: 0.92)
                    : lowered
                    ? PracticeStageColors.playerAccent
                    : PracticeStageColors.player.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(
                  _open ? VocalLevelControl.expandedWidth / 2 : 14,
                ),
                // The same shadow in both states, only faded: the springy
                // curve overshoots, and shrinking a shadow to none would
                // overshoot into a negative blur.
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: _open ? 0.18 : 0),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  // The fill: as tall as the vocals are loud.
                  AnimatedOpacity(
                    duration: motion,
                    opacity: _open ? 1 : 0,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: AnimatedFractionallySizedBox(
                        duration: ChordSyncMotion.of(
                          context,
                          ChordSyncMotion.quick,
                        ),
                        widthFactor: 1,
                        heightFactor: widget.level,
                        child: const ColoredBox(
                          key: ValueKey('vocalLevelFill'),
                          color: PracticeStageColors.onPlayer,
                        ),
                      ),
                    ),
                  ),
                  // The level, at the top of the open bar.
                  if (_open)
                    Positioned(
                      top: 12,
                      child: Text(
                        '$percent%',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: widget.level > 0.88
                                  ? PracticeStageColors.player
                                  : PracticeStageColors.onPlayer,
                            ),
                      ),
                    ),
                  // The mic, at the bottom of the bar or in the button.
                  SizedBox(
                    height: VocalLevelControl.collapsedSize,
                    child: Center(
                      child: _MicIcon(
                        muted: widget.level == 0,
                        color: _open
                            ? (widget.level > 0.1
                                  ? PracticeStageColors.player
                                  : PracticeStageColors.onPlayer)
                            : lowered
                            ? PracticeStageColors.player
                            : PracticeStageColors.textPrimary,
                      ),
                    ),
                  ),
                  // The download filling up around the mic.
                  if (_downloading && !_open)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: CircularProgressIndicator(
                          key: const ValueKey('vocalTracksProgress'),
                          // Spins until the first bytes arrive.
                          value: widget.downloadProgress! > 0
                              ? widget.downloadProgress
                              : null,
                          strokeWidth: 2.5,
                          color: PracticeStageColors.playerAccent,
                          backgroundColor: PracticeStageColors.player
                              .withValues(alpha: 0.12),
                        ),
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

/// The karaoke mic drawing (`assets/icons/vocal_mic.svg`), with a slash over
/// it when the vocals are muted.
class _MicIcon extends StatelessWidget {
  const _MicIcon({required this.muted, required this.color});

  final bool muted;
  final Color color;

  static const size = 28.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SvgPicture.asset(
            'assets/icons/vocal_mic.svg',
            key: const ValueKey('vocalMicIcon'),
            width: size,
            height: size,
            colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
          ),
          if (muted)
            Transform.rotate(
              angle: -0.785,
              child: Container(
                key: const ValueKey('vocalMicSlash'),
                width: size + 4,
                height: 2.5,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
