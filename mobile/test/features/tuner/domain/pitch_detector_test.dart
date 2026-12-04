import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chordsync/features/tuner/domain/pitch_detector.dart';
import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

const _sampleRate = 44100;
const _windowSize = 4096;

/// A tone at [frequency] made of the given overtone strengths (the first is
/// the fundamental), like a plucked string.
Float32List tone(
  double frequency, {
  List<double> harmonics = const [1],
  double amplitude = 0.5,
  double phase = 0.3,
}) {
  final samples = Float32List(_windowSize);
  for (var i = 0; i < _windowSize; i++) {
    var value = 0.0;
    for (var h = 0; h < harmonics.length; h++) {
      value +=
          harmonics[h] *
          math.sin(2 * math.pi * frequency * (h + 1) * i / _sampleRate + phase);
    }
    samples[i] = amplitude * value / harmonics.length;
  }
  return samples;
}

double shiftByCents(double frequency, double cents) =>
    frequency * math.pow(2, cents / 1200);

void main() {
  final detector = PitchDetector(sampleRate: _sampleRate);

  group('PitchDetector', () {
    for (final string in GuitarString.values) {
      test('hears the open ${string.name} string as a pure tone', () {
        final heard = detector.detect(tone(string.frequency))!;
        expect(centsBetween(heard, string.frequency).abs(), lessThan(1));
      });

      test('hears ${string.name} with guitar-like overtones', () {
        final heard = detector.detect(
          tone(string.frequency, harmonics: [1, 0.7, 0.5, 0.35, 0.2]),
        )!;
        expect(centsBetween(heard, string.frequency).abs(), lessThan(1));
      });
    }

    test('does not jump an octave when the fundamental is weak', () {
      // A phone mic barely picks up low E; its overtones are louder.
      final low = GuitarString.lowE.frequency;
      final heard = detector.detect(
        tone(low, harmonics: [0.3, 1, 0.8, 0.5, 0.3]),
      )!;
      expect(centsBetween(heard, low).abs(), lessThan(1));
    });

    for (final cents in [-30.0, -10.0, 10.0, 30.0]) {
      test('measures a string $cents cents off', () {
        final target = GuitarString.a.frequency;
        final heard = detector.detect(
          tone(shiftByCents(target, cents), harmonics: [1, 0.6, 0.4]),
        )!;
        expect(centsBetween(heard, target), closeTo(cents, 1));
      });
    }

    test('hears nothing in silence', () {
      expect(detector.detect(Float32List(_windowSize)), isNull);
    });

    test('hears nothing in noise', () {
      final random = math.Random(7);
      final noise = Float32List(_windowSize);
      for (var i = 0; i < noise.length; i++) {
        noise[i] = random.nextDouble() * 2 - 1;
      }
      expect(detector.detect(noise), isNull);
    });

    test('needs a window long enough for the lowest note', () {
      expect(detector.detect(Float32List(1000)), isNull);
    });
  });

  test('rms is 0 for silence and about 0.707 for a full sine', () {
    expect(rms(Float32List(100)), 0);
    expect(rms(tone(440, amplitude: 1)), closeTo(0.707, 0.01));
  });
}
