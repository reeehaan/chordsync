import 'package:chordsync/features/tuner/domain/pitch_smoother.dart';
import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime(2026);
  DateTime at(int ms) => start.add(Duration(milliseconds: ms));

  group('PitchSmoother', () {
    test('a single wild reading does not move the needle', () {
      final smoother = PitchSmoother();
      for (var i = 0; i < 4; i++) {
        smoother.add(110, at(i * 50));
      }
      expect(smoother.add(112, at(200)), 110);
    });

    test('keeps the note briefly after it fades, then clears', () {
      final smoother = PitchSmoother();
      smoother.add(110, at(0));
      expect(smoother.add(null, at(500)), 110);
      expect(smoother.add(null, at(1000)), isNull);
    });

    test('a new string starts fresh instead of blending', () {
      final smoother = PitchSmoother();
      for (var i = 0; i < 5; i++) {
        smoother.add(82.4, at(i * 50));
      }
      expect(smoother.add(196, at(300)), 196);
    });
  });

  group('InTuneTimer', () {
    const inTune = TunerReading(string: GuitarString.a, cents: 2);
    const flat = TunerReading(string: GuitarString.a, cents: -20);

    test('reports a string once it has stayed in tune', () {
      final timer = InTuneTimer();
      expect(timer.add(inTune, at(0)), isNull);
      expect(timer.add(inTune, at(300)), isNull);
      expect(timer.add(inTune, at(500)), GuitarString.a);
      expect(timer.add(inTune, at(800)), isNull, reason: 'only once');
    });

    test('sweeping past the centre does not count', () {
      final timer = InTuneTimer();
      timer.add(inTune, at(0));
      timer.add(flat, at(300));
      expect(timer.add(inTune, at(600)), isNull);
    });
  });
}
