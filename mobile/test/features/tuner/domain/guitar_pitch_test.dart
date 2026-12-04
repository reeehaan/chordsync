import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chordsync/features/tuner/domain/guitar_pitch.dart';
import 'package:chordsync/features/tuner/domain/pitch_detector.dart';
import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

/// A tone made of the given overtone strengths, each with its own phase.
Float32List tone(double frequency, List<double> harmonics) {
  final samples = Float32List(4096);
  for (var i = 0; i < samples.length; i++) {
    var value = 0.0;
    for (var h = 0; h < harmonics.length; h++) {
      value +=
          harmonics[h] *
          math.sin(2 * math.pi * frequency * (h + 1) * i / 44100 + h * 0.7);
    }
    samples[i] = 0.3 * value;
  }
  return samples;
}

/// Low E as a laptop or phone mic hears it: almost no fundamental and weak
/// odd overtones, so it looks like a note an octave up.
const thinLowE = [
  [0.05, 1.0, 0.05, 0.6, 0.05, 0.3],
  [0.08, 1.0, 0.1, 0.7, 0.08, 0.4],
  [0.1, 1.0, 0.15, 0.5],
];

double flatBy(double frequency, double cents) =>
    frequency * math.pow(2, -cents / 1200);

void main() {
  final detector = PitchDetector(sampleRate: 44100);
  final lowE = GuitarString.lowE.frequency;

  test('a plain search is fooled by a thin low E (why the guard exists)', () {
    final heard = detector.detect(tone(lowE, thinLowE.first))!;
    expect(centsBetween(heard, lowE), closeTo(1200, 5));
  });

  for (final harmonics in thinLowE) {
    test('auto mode hears a thin low E as low E: $harmonics', () {
      final heard = hearGuitarString(detector, tone(lowE, harmonics))!;
      expect(centsBetween(heard, lowE).abs(), lessThan(1));
    });

    test('with low E picked, a thin low E reads as low E: $harmonics', () {
      final heard = hearGuitarString(
        detector,
        tone(lowE, harmonics),
        selected: GuitarString.lowE,
      )!;
      expect(centsBetween(heard, lowE).abs(), lessThan(1));
    });
  }

  for (final cents in [-60.0, -25.0, 25.0, 60.0]) {
    test('a thin low E $cents cents off still measures right', () {
      final played = flatBy(lowE, -cents);
      final heard = hearGuitarString(detector, tone(played, thinLowE[1]))!;
      expect(centsBetween(heard, lowE), closeTo(cents, 1.5));
    });
  }

  test('a thin A is not mistaken for its octave either', () {
    final a = GuitarString.a.frequency;
    final heard = hearGuitarString(detector, tone(a, thinLowE[0]))!;
    expect(centsBetween(heard, a).abs(), lessThan(1));
  });

  for (final string in GuitarString.values) {
    test('a full ${string.name} is still heard as itself in auto mode', () {
      final heard = hearGuitarString(
        detector,
        tone(string.frequency, const [1, 0.7, 0.5, 0.35, 0.2]),
      )!;
      expect(centsBetween(heard, string.frequency).abs(), lessThan(1));
    });
  }

  test('a picked string still measures a badly slack string', () {
    final heard = hearGuitarString(
      detector,
      tone(flatBy(lowE, 300), const [1, 0.7, 0.5]),
      selected: GuitarString.lowE,
    )!;
    expect(centsBetween(heard, lowE), closeTo(-300, 1.5));
  });
}
