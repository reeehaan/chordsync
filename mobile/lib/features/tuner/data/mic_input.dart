import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

/// Where the tuner's audio comes from. The app uses [RecordMicInput]; tests
/// feed made-up tones instead.
abstract class MicInput {
  /// The rate of the samples [start] delivers.
  int get sampleRate;

  /// Asks for microphone access if it hasn't been decided yet; true if granted.
  Future<bool> requestPermission();

  /// Starts the microphone and delivers overlapping windows of samples
  /// between -1 and 1, each [AudioFrames.windowSize] long.
  Future<Stream<Float32List>> start();

  /// Turns the microphone off.
  Future<void> stop();

  Future<void> dispose();
}

/// The phone's microphone, read as raw 16-bit audio through the `record`
/// package. The recorder is only created once the tuner is first used.
class RecordMicInput implements MicInput {
  AudioRecorder? _created;
  AudioRecorder get _recorder => _created ??= AudioRecorder();

  @override
  int get sampleRate => 44100;

  @override
  Future<bool> requestPermission() => _recorder.hasPermission();

  @override
  Future<Stream<Float32List>> start() async {
    final bytes = await _recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
        // Voice processing would treat a held guitar note as noise.
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
        androidConfig: const AndroidRecordConfig(
          audioSource: AndroidAudioSource.mic,
        ),
      ),
    );
    final frames = AudioFrames();
    return bytes.expand(frames.add);
  }

  @override
  Future<void> stop() async {
    await _created?.stop();
  }

  @override
  Future<void> dispose() async {
    await _created?.dispose();
  }
}

/// Turns a stream of little-endian 16-bit audio bytes into overlapping
/// windows: each window is [windowSize] samples and a new one starts every
/// [hopSize] samples (about 46 ms at 44.1 kHz, ~20 readings a second).
class AudioFrames {
  AudioFrames({this.windowSize = 4096, this.hopSize = 2048})
    : _window = Float32List(windowSize);

  final int windowSize;
  final int hopSize;

  /// A ring: [_next] is where the next sample goes, which is also where the
  /// oldest one is once the ring is full.
  final Float32List _window;
  int _next = 0;
  int _filled = 0;
  int _sinceLast = 0;
  int? _oddByte;

  /// Adds the next [bytes] from the microphone and returns any windows they
  /// complete.
  List<Float32List> add(Uint8List bytes) {
    final out = <Float32List>[];
    var index = 0;
    if (_oddByte != null && bytes.isNotEmpty) {
      _push(_sample(_oddByte!, bytes[0]), out);
      _oddByte = null;
      index = 1;
    }
    for (; index + 1 < bytes.length; index += 2) {
      _push(_sample(bytes[index], bytes[index + 1]), out);
    }
    if (index < bytes.length) _oddByte = bytes[index];
    return out;
  }

  static double _sample(int low, int high) {
    var value = low | (high << 8);
    if (value >= 0x8000) value -= 0x10000;
    return value / 32768;
  }

  void _push(double sample, List<Float32List> out) {
    _window[_next] = sample;
    _next = (_next + 1) % windowSize;
    if (_filled < windowSize) _filled++;
    _sinceLast++;
    if (_filled == windowSize && _sinceLast >= hopSize) {
      _sinceLast = 0;
      // Unroll the ring, oldest sample first.
      final frame = Float32List(windowSize);
      final tail = windowSize - _next;
      frame.setRange(0, tail, _window, _next);
      frame.setRange(tail, windowSize, _window);
      out.add(frame);
    }
  }
}
