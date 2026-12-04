import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../design_system/haptics.dart';
import '../../analysis/presentation/tuner_home_v2.dart';
import '../application/tuner_controller.dart';
import '../data/mic_input.dart';
import 'all_tuned_dialog.dart';

/// The Tuner tab with the microphone connected.
///
/// The app keeps every tab alive, so this keeps the microphone on only while
/// the tab is [active] and the app is on screen. Once the person has started
/// tuning, coming back to the tab picks up listening again.
///
/// When all six strings are in tune it turns the microphone off and offers
/// to go and practise.
class TunerTab extends StatefulWidget {
  const TunerTab({
    super.key,
    required this.active,
    this.onPractise,
    this.mic,
    this.clock,
  });

  /// True while the Tuner tab is the one showing.
  final bool active;

  /// Called when the person, guitar tuned, chooses to start practising.
  final VoidCallback? onPractise;

  /// Where audio comes from; the phone's microphone when null.
  final MicInput? mic;

  /// The time, for tests; the real clock when null.
  final DateTime Function()? clock;

  /// How long the last string shows green before the dialog appears.
  static const celebrateAfter = Duration(milliseconds: 700);

  @override
  State<TunerTab> createState() => _TunerTabState();
}

class _TunerTabState extends State<TunerTab> with WidgetsBindingObserver {
  late final TunerController _controller;

  /// The person asked to tune (tapped "Tap to tune" or a string).
  bool _wantsMic = false;
  bool _appVisible = true;

  /// Waits a moment after the last string before the dialog.
  Timer? _celebrateTimer;

  /// Every string is in tune but the dialog hasn't been shown yet, because
  /// the person had already left the tab.
  bool _dialogOwed = false;

  @override
  void initState() {
    super.initState();
    _controller = TunerController(
      mic: widget.mic ?? RecordMicInput(),
      clock: widget.clock,
      onStringTuned: _onStringTuned,
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(TunerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _sync();
      // Not mid-build: a dialog can only open once this frame is done.
      if (widget.active && _dialogOwed) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _celebrate());
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _appVisible = true;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _appVisible = false;
      case AppLifecycleState.inactive:
        return; // A passing system sheet; keep listening.
    }
    _sync();
  }

  void _sync() {
    if (widget.active && _wantsMic && _appVisible) {
      _controller.start();
    } else {
      _controller.stop();
    }
  }

  void _startTuning() {
    _wantsMic = true;
    _sync();
  }

  /// The person stopped part way. Strings already in tune keep their dots, so
  /// tapping to tune again carries on from there.
  void _stopTuning() {
    _wantsMic = false;
    _controller.selectString(null);
    _sync();
  }

  void _onStringTuned(GuitarString string) {
    if (!_controller.allTuned) {
      Haptics.success();
      return;
    }
    // Let the last string show green for a moment; the dialog has its own
    // haptic.
    _celebrateTimer?.cancel();
    _celebrateTimer = Timer(TunerTab.celebrateAfter, () {
      _wantsMic = false;
      _sync();
      _dialogOwed = true;
      if (widget.active) _celebrate();
    });
  }

  Future<void> _celebrate() async {
    if (!mounted || !_dialogOwed) return;
    _dialogOwed = false;
    final choice = await showAllTunedDialog(context);
    if (!mounted) return;
    _controller.resetTuned();
    if (choice == AllTunedChoice.practise) widget.onPractise?.call();
  }

  @override
  void dispose() {
    _celebrateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => TunerHomeV2(
        reading: _controller.reading,
        listening: _controller.listening,
        micDenied: _controller.permissionDenied,
        tunedStrings: _controller.tunedStrings,
        selectedString: _controller.selectedString,
        onTapToTune: _startTuning,
        onStop: _stopTuning,
        onStringSelected: (string) {
          _controller.selectString(string);
          _startTuning();
        },
        onInstrumentChanged: _controller.setInstrument,
      ),
    );
  }
}
