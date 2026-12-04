import 'package:vocal_mix/vocal_mix.dart';

import '../../analysis/application/analyzed_practice_session.dart';
import '../../analysis/application/practice_preparation_error.dart';
import 'practice_audio_player.dart';
import 'practice_playback_controller.dart';
import 'practice_playback_synchronizer.dart';
import 'vocal_mix_practice_audio_player.dart';

/// Makes the player for a song: from its own file, or with its vocal tracks
/// when it has them.
typedef PracticeAudioPlayerFactory =
    PracticeAudioPlayer Function(AnalyzedPracticeSession session);

class PracticeSessionFactory {
  PracticeSessionFactory({PracticeAudioPlayerFactory? audioPlayerFactory})
    : _audioPlayerFactory = audioPlayerFactory ?? _createFileAudioPlayer;

  final PracticeAudioPlayerFactory _audioPlayerFactory;

  Future<PreparedPracticeSession> create(
    AnalyzedPracticeSession session, {
    VoidCallback? onPositionChanged,
    VoidCallback? onStatusChanged,
    VoidCallback? onLoopChanged,
  }) async {
    PracticePlaybackSynchronizer? synchronizer;
    try {
      final audioPlayer = _audioPlayerFactory(session);
      final playbackController = PracticePlaybackController(
        session.practiceTimeline,
      );
      synchronizer = PracticePlaybackSynchronizer(
        audioPlayer: audioPlayer,
        playbackController: playbackController,
        onPositionChanged: onPositionChanged,
        onStatusChanged: onStatusChanged,
        onLoopChanged: onLoopChanged,
      );
      synchronizer.start();
      await audioPlayer.load();
      return PreparedPracticeSession._(
        analyzedSession: session,
        audioPlayer: audioPlayer,
        playbackController: playbackController,
        synchronizer: synchronizer,
      );
    } on Object {
      await synchronizer?.dispose();
      throw const PracticePreparationException(
        PracticePreparationErrorCode.initializationFailed,
        'The local practice session could not be initialized.',
      );
    }
  }
}

class PreparedPracticeSession {
  PreparedPracticeSession._({
    required this.analyzedSession,
    required this.audioPlayer,
    required this.playbackController,
    required this.synchronizer,
  });

  final AnalyzedPracticeSession analyzedSession;
  final PracticeAudioPlayer audioPlayer;
  final PracticePlaybackController playbackController;
  final PracticePlaybackSynchronizer synchronizer;
  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await synchronizer.dispose();
  }
}

PracticeAudioPlayer _createFileAudioPlayer(AnalyzedPracticeSession session) {
  final original = JustAudioPracticeAudioPlayer(
    filePath: session.audioFile.path,
  );
  // The vocal tracks play on iOS's audio engine; elsewhere the song plays
  // as one file and the vocal control stays hidden. On iOS every song gets
  // the vocal player, so tracks downloaded during practice can be added.
  if (!VocalMixPlayer.isSupported) return original;
  return VocalMixPracticeAudioPlayer(
    original: original,
    vocalsFile: session.vocalsFile,
    instrumentalFile: session.instrumentalFile,
    initialVocalLevel: session.vocalLevel,
    startOnTracks: session.playsFromTracksOnly,
  );
}
