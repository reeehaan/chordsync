import 'analyzed_practice_session.dart';

/// Where a song's vocal tracks come from when they aren't on the phone yet.
abstract interface class VocalTrackSource {
  /// Whether the cloud is already known to have vocal tracks for this song.
  bool hasVocalTracks(String jobId);

  /// Asks the cloud whether it has vocal tracks for this song, for a song
  /// the lists haven't caught up with (one just analysed here). False when
  /// it has none or can't be reached.
  Future<bool> checkVocalTracks(String jobId);

  /// Downloads the song's vocal tracks, saves the song with them, and returns
  /// it. [onProgress] runs from 0 to 1.
  Future<AnalyzedPracticeSession> downloadVocalTracks(
    AnalyzedPracticeSession session, {
    void Function(double progress)? onProgress,
  });
}
