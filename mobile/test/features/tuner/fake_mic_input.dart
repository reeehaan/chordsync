import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chordsync/features/tuner/data/mic_input.dart';

/// A microphone the test plays tones into.
class FakeMicInput implements MicInput {
  FakeMicInput({this.grant = true});

  bool grant;
  int permissionRequests = 0;
  int starts = 0;
  int stops = 0;
  bool disposed = false;
  StreamController<Float32List>? _frames;

  bool get running => _frames != null;

  @override
  int get sampleRate => 44100;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return grant;
  }

  @override
  Future<Stream<Float32List>> start() async {
    starts++;
    _frames = StreamController<Float32List>();
    return _frames!.stream;
  }

  @override
  Future<void> stop() async {
    stops++;
    final frames = _frames;
    _frames = null;
    unawaited(frames?.close());
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  /// Plays one window of a plucked-string tone at [frequency].
  void play(double frequency, {double amplitude = 0.3}) {
    final samples = Float32List(4096);
    for (var i = 0; i < samples.length; i++) {
      final t = 2 * math.pi * frequency * i / sampleRate;
      samples[i] =
          amplitude *
          (math.sin(t) + 0.6 * math.sin(2 * t) + 0.3 * math.sin(3 * t)) /
          1.9;
    }
    _frames!.add(samples);
  }

  void silence() => _frames!.add(Float32List(4096));
}
