import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/mic_input.dart';
import '../domain/guitar_pitch.dart';
import '../domain/pitch_detector.dart';
import '../domain/pitch_smoother.dart';
import '../domain/tuning.dart';

/// Runs the tuner: listens to the microphone, finds the pitch of each window,
/// steadies it, and turns it into the reading the Tuner tab draws.
class TunerController extends ChangeNotifier {
  TunerController({
    required MicInput mic,
    this.onStringTuned,
    DateTime Function()? clock,
  }) : _mic = mic,
       _clock = clock ?? DateTime.now,
       _detector = PitchDetector(sampleRate: mic.sampleRate);

  final MicInput _mic;
  final DateTime Function() _clock;
  final PitchDetector _detector;
  final _smoother = PitchSmoother();
  final _inTuneTimer = InTuneTimer();

  /// Called the first time each string is held in tune.
  final ValueChanged<GuitarString>? onStringTuned;

  /// How loud a window has to be to be listened to, by instrument. An
  /// electric guitar heard unplugged through a phone mic is much quieter.
  static const noiseGate = {
    TunerInstrument.acoustic: 0.006,
    TunerInstrument.electric: 0.002,
  };

  StreamSubscription<Float32List>? _frames;

  /// Bumped on every start and stop, so a start still waiting for the
  /// permission prompt is dropped if the tuner was stopped meanwhile.
  int _session = 0;

  bool get listening => _listening;
  bool _listening = false;

  /// True after the person turned down microphone access.
  bool get permissionDenied => _permissionDenied;
  bool _permissionDenied = false;

  TunerReading? get reading => _reading;
  TunerReading? _reading;

  /// The string being tuned, or null to follow whichever string is played.
  GuitarString? get selectedString => _selectedString;
  GuitarString? _selectedString;

  Set<GuitarString> get tunedStrings => Set.unmodifiable(_tunedStrings);
  final _tunedStrings = <GuitarString>{};

  /// True once every string has been held in tune.
  bool get allTuned => _tunedStrings.length == GuitarString.values.length;

  TunerInstrument get instrument => _instrument;
  TunerInstrument _instrument = TunerInstrument.acoustic;

  bool _disposed = false;

  /// Turns the microphone on, asking for access the first time.
  Future<void> start() async {
    if (_listening || _disposed) return;
    final session = ++_session;
    final granted = await _mic.requestPermission();
    if (session != _session || _disposed) return;
    _permissionDenied = !granted;
    if (!granted) {
      notifyListeners();
      return;
    }
    final Stream<Float32List> frames;
    try {
      frames = await _mic.start();
    } catch (error) {
      debugPrint('Tuner could not start the microphone: $error');
      return;
    }
    if (session != _session || _disposed) {
      await _mic.stop();
      return;
    }
    _frames = frames.listen(_onFrame);
    _listening = true;
    notifyListeners();
  }

  /// Turns the microphone off and clears the reading.
  Future<void> stop() async {
    _session++;
    final frames = _frames;
    _frames = null;
    final wasListening = _listening;
    _listening = false;
    _reading = null;
    _smoother.reset();
    _inTuneTimer.add(null, _clock());
    if (!_disposed) notifyListeners();
    // Turn the mic off first; the subscription can finish cancelling after.
    final cancelling = frames?.cancel();
    if (wasListening) await _mic.stop();
    await cancelling;
  }

  /// Starts a fresh round of tuning: no string ticked off, none picked.
  void resetTuned() {
    _tunedStrings.clear();
    _selectedString = null;
    _smoother.reset();
    _inTuneTimer.add(null, _clock());
    _reading = null;
    notifyListeners();
  }

  /// Locks the tuner to [string], or back to following any string when null.
  void selectString(GuitarString? string) {
    if (string == _selectedString) return;
    _selectedString = string;
    _smoother.reset();
    _reading = null;
    notifyListeners();
  }

  void setInstrument(TunerInstrument instrument) {
    if (instrument == _instrument) return;
    _instrument = instrument;
    notifyListeners();
  }

  void _onFrame(Float32List frame) {
    final now = _clock();
    final loud = rms(frame) >= noiseGate[_instrument]!;
    final heard = loud
        ? hearGuitarString(_detector, frame, selected: _selectedString)
        : null;
    final pitch = _smoother.add(heard, now);
    final reading = pitch == null
        ? null
        : readingFor(pitch, selected: _selectedString);

    final tuned = _inTuneTimer.add(reading, now);
    if (tuned != null && _tunedStrings.add(tuned)) {
      onStringTuned?.call(tuned);
    }

    if (reading?.string == _reading?.string &&
        reading?.cents == _reading?.cents &&
        tuned == null) {
      return;
    }
    _reading = reading;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session++;
    unawaited(_frames?.cancel());
    _frames = null;
    // Disposing the recorder also stops it.
    unawaited(_mic.dispose());
    super.dispose();
  }
}
