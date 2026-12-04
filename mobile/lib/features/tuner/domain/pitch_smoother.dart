import 'tuning.dart';

/// Steadies the raw pitches the detector hears so the tuner's needle doesn't
/// jitter, and keeps the last note on screen briefly after it fades.
class PitchSmoother {
  PitchSmoother({
    this.size = 5,
    this.hold = const Duration(milliseconds: 900),
    this.jumpCents = 80,
  });

  /// How many recent pitches the median is taken over.
  final int size;

  /// How long the last note stays after the string goes quiet.
  final Duration hold;

  /// A pitch this far from the current one is a new note: start over rather
  /// than blend the two.
  final double jumpCents;

  final _recent = <double>[];
  DateTime? _lastHeard;
  double? _current;

  /// Takes the next pitch (null when nothing clear was heard) at time [now]
  /// and returns the steadied pitch, or null once the note has gone.
  double? add(double? frequency, DateTime now) {
    if (frequency == null) {
      final last = _lastHeard;
      if (last == null || now.difference(last) > hold) reset();
      return _current;
    }
    final current = _current;
    if (current != null && centsBetween(frequency, current).abs() > jumpCents) {
      _recent.clear();
    }
    _recent.add(frequency);
    if (_recent.length > size) _recent.removeAt(0);
    _lastHeard = now;
    return _current = _median(_recent);
  }

  void reset() {
    _recent.clear();
    _lastHeard = null;
    _current = null;
  }

  static double _median(List<double> values) {
    final sorted = [...values]..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
  }
}

/// Decides when a string has been in tune long enough to count as tuned, so a
/// pitch that merely sweeps past the centre doesn't tick it off.
class InTuneTimer {
  InTuneTimer({this.needed = const Duration(milliseconds: 500)});

  final Duration needed;

  GuitarString? _string;
  DateTime? _since;

  /// Feeds the latest [reading] at time [now]. Returns the string the moment
  /// it has been in tune for [needed], once per stretch of being in tune.
  GuitarString? add(TunerReading? reading, DateTime now) {
    if (reading == null || !reading.inTune) {
      _string = null;
      _since = null;
      return null;
    }
    if (reading.string != _string) {
      _string = reading.string;
      _since = now;
      return null;
    }
    final since = _since;
    if (since != null && now.difference(since) >= needed) {
      _since = null; // Report once until it drifts out and back.
      return reading.string;
    }
    return null;
  }
}
