import 'dart:typed_data';

import 'package:chordsync/features/tuner/data/mic_input.dart';
import 'package:flutter_test/flutter_test.dart';

/// Little-endian 16-bit bytes for [samples].
Uint8List pcm(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  test('converts 16-bit samples to -1..1', () {
    final frames = AudioFrames(windowSize: 4, hopSize: 4);
    final out = frames.add(pcm([0, 16384, -32768, 32767]));
    expect(out, hasLength(1));
    expect(out.single[0], 0);
    expect(out.single[1], 0.5);
    expect(out.single[2], -1);
    expect(out.single[3], closeTo(1, 0.0001));
  });

  test('waits for a full window, then emits one every hop, oldest first', () {
    final frames = AudioFrames(windowSize: 4, hopSize: 2);
    expect(frames.add(pcm([1, 2, 3])), isEmpty);
    final first = frames.add(pcm([4]));
    expect(first.single.map((s) => (s * 32768).round()), [1, 2, 3, 4]);
    expect(frames.add(pcm([5])), isEmpty);
    final second = frames.add(pcm([6]));
    expect(second.single.map((s) => (s * 32768).round()), [3, 4, 5, 6]);
  });

  test('joins a sample split across two chunks', () {
    final frames = AudioFrames(windowSize: 2, hopSize: 2);
    final bytes = pcm([1000, -1000]);
    expect(frames.add(bytes.sublist(0, 3)), isEmpty);
    final out = frames.add(bytes.sublist(3));
    expect(out.single.map((s) => (s * 32768).round()), [1000, -1000]);
  });
}
