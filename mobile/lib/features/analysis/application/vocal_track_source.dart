import 'analyzed_practice_session.dart';

/// Where a song's vocal tracks come from when they aren't on the phone yet.
abstract interface class VocalTrackSource {
  /// Whether the cloud has vocal tracks for this song.
  bool hasVocalTracks(String jobId);

  /// Downloads the song's vocal tracks, saves the song with them, and returns
  /// it. [onProgress] runs from 0 to 1.
  Future<AnalyzedPracticeSession> downloadVocalTracks(
    AnalyzedPracticeSession session, {
    void Function(double progress)? onProgress,
  });
}
