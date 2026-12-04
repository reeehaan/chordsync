import 'dart:math' as math;
import 'dart:typed_data';

/// Finds the pitch of a short window of audio with the YIN algorithm
/// (de Cheveigné & Kawahara, 2002).
///
/// YIN compares the signal with delayed copies of itself. When the delay
/// equals one period of the note, the copy lines up and the difference drops
/// to nearly zero; the first such delay is the period, and the pitch is
/// `sampleRate / period`. Looking for the *first* clear dip is what keeps it
/// from reporting an overtone, which plain FFT peak picking often does on a
/// guitar.
class PitchDetector {
  PitchDetector({
    required this.sampleRate,
    this.minFrequency = 60,
    this.maxFrequency = 1000,
    this.threshold = 0.15,
    this.looseThreshold = 0.4,
  });

  final int sampleRate;

  /// Lowest pitch looked for when no range is given.
  final double minFrequency;

  /// Highest pitch looked for when no range is given.
  final double maxFrequency;

  /// How clear a dip has to be to count (lower is stricter).
  final double threshold;

  /// Within a narrow range around an expected note, the deepest dip counts
  /// if it is under this, even when none is under [threshold].
  final double looseThreshold;

  /// The lowest pitch any search can reach: half an octave under low E with
  /// some room to spare. Sets the longest delay worked out.
  static const lowestFrequency = 50.0;

  /// The longest delay worked out, in samples. A window needs twice this.
  int get maxLag => (sampleRate / lowestFrequency).ceil();

  Float32List? _lastSamples;
  Float64List? _lastNormalised;

  /// The pitch of [samples] in hertz, or null when there is no clear note.
  ///
  /// With [near], only pitches within [semitones] of it are considered: when
  /// the person has said which string they are tuning, an overtone an octave
  /// up can't be mistaken for the note.
  double? detect(Float32List samples, {double? near, double semitones = 7}) {
    final normalised = _normalise(samples);
    if (normalised == null) return null;
    if (near == null) {
      return _pick(normalised, _lag(maxFrequency), _lag(minFrequency));
    }
    final spread = math.pow(2, semitones / 12).toDouble();
    return _pick(
      normalised,
      _lag(near * spread),
      _lag(math.max(near / spread, lowestFrequency)),
      loose: true,
    );
  }

  int _lag(double frequency) =>
      (sampleRate / frequency).round().clamp(2, maxLag - 1);

  /// YIN's difference function, normalised by its running mean, for delays
  /// 0..[maxLag]. Kept for the last window so a second search over a
  /// different range doesn't redo the work.
  Float64List? _normalise(Float32List samples) {
    if (identical(samples, _lastSamples)) return _lastNormalised;
    final maxLag = this.maxLag;
    final window = samples.length - maxLag;
    Float64List? normalised;
    if (window >= maxLag) {
      normalised = Float64List(maxLag + 1);
      normalised[0] = 1;
      var runningSum = 0.0;
      for (var lag = 1; lag <= maxLag; lag++) {
        var sum = 0.0;
        for (var i = 0; i < window; i++) {
          final delta = samples[i] - samples[i + lag];
          sum += delta * delta;
        }
        runningSum += sum;
        normalised[lag] = runningSum == 0 ? 1 : sum * lag / runningSum;
      }
    }
    _lastSamples = samples;
    return _lastNormalised = normalised;
  }

  /// The pitch of the first clear dip between delays [from] and [to], or
  /// with [loose] the deepest dip there if none is clear.
  double? _pick(
    Float64List normalised,
    int from,
    int to, {
    bool loose = false,
  }) {
    int? lag;
    for (var candidate = from; candidate < to; candidate++) {
      if (normalised[candidate] < threshold) {
        while (candidate + 1 < to &&
            normalised[candidate + 1] < normalised[candidate]) {
          candidate++;
        }
        lag = candidate;
        break;
      }
    }
    if (lag == null && loose) {
      var best = from;
      for (var candidate = from + 1; candidate < to; candidate++) {
        if (normalised[candidate] < normalised[best]) best = candidate;
      }
      // An edge of the range is a slope, not a dip.
      if (normalised[best] < looseThreshold && best > from && best < to - 1) {
        lag = best;
      }
    }
    if (lag == null) return null;

    // Fit a parabola through the dip for a period between whole samples.
    final before = normalised[lag - 1];
    final at = normalised[lag];
    final after = normalised[lag + 1];
    final curve = before - 2 * at + after;
    final shift = curve == 0 ? 0.0 : (before - after) / (2 * curve);
    return sampleRate / (lag + shift);
  }
}

/// The loudness of [samples]: root mean square, 0 for silence and 1 for a
/// full-scale square wave.
double rms(Float32List samples) {
  if (samples.isEmpty) return 0;
  var sum = 0.0;
  for (final sample in samples) {
    sum += sample * sample;
  }
  return math.sqrt(sum / samples.length);
}
