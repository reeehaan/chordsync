import 'dart:math' as math;

/// The six open strings of a guitar in standard tuning, low to high, with the
/// frequency each one should ring at (A4 = 440 Hz).
enum GuitarString {
  lowE('E', '2', 82.41),
  a('A', '2', 110.00),
  d('D', '3', 146.83),
  g('G', '3', 196.00),
  b('B', '3', 246.94),
  highE('E', '4', 329.63);

  const GuitarString(this.note, this.octave, this.frequency);

  final String note;
  final String octave;

  /// The in-tune frequency, in hertz.
  final double frequency;
}

/// What the microphone heard: the string being played and how far off it is,
/// in cents (100 cents is one semitone; negative is flat).
class TunerReading {
  const TunerReading({required this.string, required this.cents});

  final GuitarString string;
  final double cents;

  /// Close enough to call in tune.
  static const inTuneCents = 5.0;

  bool get inTune => cents.abs() <= inTuneCents;

  @override
  String toString() => 'TunerReading(${string.name}, $cents)';
}

/// Acoustic or electric: only changes how the tuner listens.
enum TunerInstrument { acoustic, electric }

/// How far [frequency] is from [target], in cents.
double centsBetween(double frequency, double target) =>
    1200 * math.log(frequency / target) / math.ln2;

/// The string whose open note is closest to [frequency].
GuitarString nearestString(double frequency) {
  var best = GuitarString.lowE;
  var bestDistance = double.infinity;
  for (final string in GuitarString.values) {
    final distance = centsBetween(frequency, string.frequency).abs();
    if (distance < bestDistance) {
      best = string;
      bestDistance = distance;
    }
  }
  return best;
}

/// Turns a heard [frequency] into a reading: against [selected] when the
/// person picked a string, otherwise against the nearest string.
TunerReading readingFor(double frequency, {GuitarString? selected}) {
  final string = selected ?? nearestString(frequency);
  return TunerReading(
    string: string,
    cents: centsBetween(frequency, string.frequency),
  );
}
