import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an octave is 1200 cents and a semitone 100', () {
    expect(centsBetween(220, 110), closeTo(1200, 1e-9));
    expect(centsBetween(110, 220), closeTo(-1200, 1e-9));
    expect(centsBetween(466.16, 440), closeTo(100, 0.1));
  });

  test('picks the nearest string', () {
    expect(nearestString(82), GuitarString.lowE);
    expect(nearestString(85), GuitarString.lowE);
    expect(nearestString(108), GuitarString.a);
    expect(nearestString(200), GuitarString.g);
    expect(nearestString(330), GuitarString.highE);
  });

  test('a slack low E reads flat against low E', () {
    final reading = readingFor(80);
    expect(reading.string, GuitarString.lowE);
    expect(reading.cents, closeTo(-51, 1));
    expect(reading.inTune, isFalse);
  });

  test('a picked string is measured even when another is nearer', () {
    final reading = readingFor(100, selected: GuitarString.a);
    expect(reading.string, GuitarString.a);
    expect(reading.cents, closeTo(-165, 1));
  });

  test('within 5 cents is in tune', () {
    expect(readingFor(110.2).inTune, isTrue);
    expect(readingFor(111).inTune, isFalse);
  });
}
