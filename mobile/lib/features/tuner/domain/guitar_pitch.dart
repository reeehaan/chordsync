import 'dart:typed_data';

import 'pitch_detector.dart';
import 'tuning.dart';

/// The pitch of an open guitar string in [samples], or null if none is clear.
///
/// Phone and laptop mics barely pick up the lowest notes, so on low E (and
/// sometimes A) the overtone an octave up can be louder than the note itself
/// and the detector hears that instead. Two guards:
///
/// * With a [selected] string, only pitches around that string are looked at.
/// * Otherwise, a pitch that is no open string but whose half or third is,
///   is checked again around that string, and the lower note is taken if the
///   sound repeats there too.
double? hearGuitarString(
  PitchDetector detector,
  Float32List samples, {
  GuitarString? selected,
}) {
  if (selected != null) {
    return detector.detect(samples, near: selected.frequency);
  }
  final heard = detector.detect(samples);
  if (heard == null || _nearAString(heard)) return heard;
  for (final divisor in const [2, 3]) {
    final under = heard / divisor;
    final string = nearestString(under);
    if (centsBetween(under, string.frequency).abs() > _closeCents) continue;
    final lower = detector.detect(
      samples,
      near: string.frequency,
      semitones: 2,
    );
    if (lower != null && centsBetween(lower, under).abs() <= 50) return lower;
  }
  return heard;
}

/// How far off a string can be and still count as "that string, out of tune".
const _closeCents = 100.0;

bool _nearAString(double frequency) =>
    centsBetween(frequency, nearestString(frequency).frequency).abs() <=
    _closeCents;
