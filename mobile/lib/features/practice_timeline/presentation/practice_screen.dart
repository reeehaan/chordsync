import 'dart:async';

import 'package:flutter/material.dart';

import '../../analysis/application/analyzed_practice_session.dart';
import '../../analysis/application/vocal_track_source.dart';
import '../../analysis/data/analysis_client_errors.dart';
import '../application/practice_audio_player.dart';
import '../application/practice_playback_controller.dart';
import '../application/practice_playback_status.dart';
import '../application/practice_playback_synchronizer.dart';
import '../application/practice_session_factory.dart';
import '../application/screen_awake.dart';
import '../data/chord_transposition.dart';
import '../data/shared_timeline_asset_loader.dart';
import '../data/shared_timeline.dart';
import '../data/song_identity.dart';
import 'capo_settings_sheet.dart';
import 'chord_diagram_strip.dart';
import 'music_only_views.dart';
import 'practice_sheet_header.dart';
import 'practice_stage_colors.dart';
import 'practice_stage_theme.dart';
import 'practice_transport_bar.dart';
import 'song_sheet_lyrics.dart';
import 'vocal_level_control.dart';

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({
    super.key,
    this.audioPlayer,
    this.analyzedSession,
    this.sessionFactory,
    this.screenAwake = const WakelockScreenAwake(),
    this.onProgress,
    this.onSessionChanged,
    this.vocalTracks,
  }) : assert(
         audioPlayer == null || analyzedSession == null,
         'Provide either a fixture audio player or an analyzed session.',
       );

  final PracticeAudioPlayer? audioPlayer;
  final AnalyzedPracticeSession? analyzedSession;
  final PracticeSessionFactory? sessionFactory;
  final ScreenAwake screenAwake;

  /// Called on every playback tick with how far into the song the person has
  /// got, so a caller can remember it (e.g. for a "continue practising" card)
  /// once this screen closes.
  final ValueChanged<Duration>? onProgress;

  /// Called with the song as it now is (its vocal tracks downloaded, or its
  /// vocal level changed), so it can be saved.
  final ValueChanged<AnalyzedPracticeSession>? onSessionChanged;

  /// Where to get a song's vocal tracks when they aren't on the phone yet.
  final VocalTrackSource? vocalTracks;

  /// Shows the chord's length as one segment per beat. Turn this off to go
  /// back to the plain progress bar.
  static const showBeatSegments = true;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  PracticeAudioPlayer? _audioPlayer;
  PracticePlaybackController? _controller;
  PracticePlaybackSynchronizer? _synchronizer;
  PreparedPracticeSession? _preparedSession;
  SharedTimeline? _timeline;
  double _maximumPosition = 0;
  bool _isLoaded = false;
  Object? _loadError;
  int _capoFret = 0;
  bool _screenKeptAwake = false;

  /// The song as it is now: it gains vocal tracks and a vocal level during
  /// practice.
  late AnalyzedPracticeSession? _session = widget.analyzedSession;

  /// How far the vocal tracks have downloaded, while they are.
  double? _vocalDownload;

  /// The cloud turned out to have no vocal tracks for this song.
  bool _vocalTracksMissing = false;

  /// The cloud was asked and does have vocal tracks for this song, though the
  /// song lists didn't say (it was just analysed here).
  bool _vocalTracksFound = false;

  @override
  void initState() {
    super.initState();
    _loadPractice();
  }

  Future<void> _loadPractice() async {
    try {
      final analyzedSession = widget.analyzedSession;
      if (analyzedSession != null) {
        await _loadAnalyzedPractice(analyzedSession);
        return;
      }

      final timeline = await SharedTimelineAssetLoader.load();
      final audioPlayer = widget.audioPlayer ?? JustAudioPracticeAudioPlayer();
      final controller = PracticePlaybackController(timeline);
      final synchronizer = PracticePlaybackSynchronizer(
        audioPlayer: audioPlayer,
        playbackController: controller,
        onPositionChanged: _refreshFromAudio,
        onStatusChanged: _refreshFromAudio,
        onLoopChanged: _refreshFromAudio,
      );

      _audioPlayer = audioPlayer;
      _controller = controller;
      _synchronizer = synchronizer;
      _timeline = timeline;
      synchronizer.start();
      await audioPlayer.load();

      if (!mounted) return;
      final audioDuration = audioPlayer.duration;
      setState(() {
        _maximumPosition = audioDuration == null
            ? timeline.endTime
            : audioDuration.inMicroseconds / Duration.microsecondsPerSecond;
        _isLoaded = true;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _loadError = error);
    }
  }

  Future<void> _loadAnalyzedPractice(
    AnalyzedPracticeSession analyzedSession,
  ) async {
    final prepared = await (widget.sessionFactory ?? PracticeSessionFactory())
        .create(
          analyzedSession,
          onPositionChanged: _refreshFromAudio,
          onStatusChanged: _refreshFromAudio,
          onLoopChanged: _refreshFromAudio,
        );
    if (!mounted) {
      await prepared.dispose();
      return;
    }

    _preparedSession = prepared;
    _audioPlayer = prepared.audioPlayer;
    _controller = prepared.playbackController;
    _synchronizer = prepared.synchronizer;
    _timeline = analyzedSession.practiceTimeline;
    unawaited(_lookForVocalTracks());
    final audioDuration = prepared.audioPlayer.duration;
    setState(() {
      _maximumPosition = audioDuration == null
          ? analyzedSession.timeline.endTime
          : audioDuration.inMicroseconds / Duration.microsecondsPerSecond;
      _isLoaded = true;
    });
  }

  void _refreshFromAudio() {
    if (!mounted) return;
    _updateScreenAwake();
    final position = _controller?.position;
    if (position != null) widget.onProgress?.call(position);
    setState(() {});
  }

  /// The screen stays lit while the song plays; paused, it may dim as usual.
  void _updateScreenAwake() {
    final playing = _synchronizer?.status == PracticePlaybackStatus.playing;
    if (playing == _screenKeptAwake) return;
    _screenKeptAwake = playing;
    unawaited(widget.screenAwake.setAwake(playing));
  }

  Future<void> _runAudioAction(Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  Future<void> _seek(double seconds) {
    return _runAudioAction(
      () => _synchronizer!.seek(
        Duration(
          microseconds: (seconds * Duration.microsecondsPerSecond).round(),
        ),
      ),
    );
  }

  Future<void> _setSpeed(double speed) async {
    await _runAudioAction(() async {
      await _synchronizer!.setSpeed(speed);
    });
    if (mounted) setState(() {});
  }

  /// Whether to show the vocal control: the song's tracks are here, or they
  /// are in the cloud and this player can take them.
  bool get _showVocalControl {
    final player = _audioPlayer;
    if (player == null) return false;
    if (player.supportsVocalLevel) return true;
    final session = _session;
    return session != null &&
        !_vocalTracksMissing &&
        player.canAddVocalTracks &&
        (_vocalTracksFound ||
            (widget.vocalTracks?.hasVocalTracks(session.job.jobId) ?? false));
  }

  /// A song the lists don't know about may still have vocal tracks in the
  /// cloud, so ask once when practice opens.
  Future<void> _lookForVocalTracks() async {
    final source = widget.vocalTracks;
    final session = _session;
    final player = _audioPlayer;
    if (source == null || session == null || player == null) return;
    if (player.supportsVocalLevel || !player.canAddVocalTracks) return;
    if (source.hasVocalTracks(session.job.jobId)) return;
    final found = await source.checkVocalTracks(session.job.jobId);
    if (found && mounted) setState(() => _vocalTracksFound = true);
  }

  Future<void> _getVocalTracks() async {
    final source = widget.vocalTracks;
    final session = _session;
    final player = _audioPlayer;
    if (source == null || session == null || player == null) return;
    setState(() => _vocalDownload = 0);
    try {
      final updated = await source.downloadVocalTracks(
        session,
        onProgress: (value) {
          if (mounted) setState(() => _vocalDownload = value);
        },
      );
      await player.addVocalTracks(
        vocals: updated.vocalsFile!,
        instrumental: updated.instrumentalFile!,
      );
      _session = updated;
      widget.onSessionChanged?.call(updated);
    } on AnalysisApiException catch (error) {
      if (!mounted) return;
      if (error.code == 'vocal_tracks_not_found') {
        _vocalTracksMissing = true;
        _say("Vocal control isn't available for this song yet.");
      } else {
        _say("Couldn't download the vocal tracks. Try again.");
      }
    } on Object {
      if (mounted) _say("Couldn't download the vocal tracks. Try again.");
    }
    if (mounted) setState(() => _vocalDownload = null);
  }

  void _say(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  void _keepVocalLevel(double level) {
    final session = _session;
    if (session == null) return;
    _session = session.withVocalLevel(level);
    widget.onSessionChanged?.call(_session!);
  }

  Future<void> _setVocalLevel(double level) async {
    final player = _audioPlayer;
    if (player == null) return;
    final setting = player.setVocalLevel(level);
    setState(() {});
    try {
      await setting;
    } on Object {
      if (!mounted) return;
      _say("The vocal tracks couldn't be played.");
    }
    if (mounted) setState(() {});
  }

  String _formatLoopPosition(Duration position) {
    final seconds = position.inMicroseconds / Duration.microsecondsPerSecond;
    return '${seconds.toStringAsFixed(1)} s';
  }

  String _loopRangeLabel(PracticePlaybackSynchronizer synchronizer) {
    final start = synchronizer.loopStart;
    final end = synchronizer.loopEnd;
    if (start == null) return 'Not set';
    if (end == null) return 'A: ${_formatLoopPosition(start)} | B: —';
    return '${_formatLoopPosition(start)} → ${_formatLoopPosition(end)}';
  }

  @override
  void dispose() {
    if (_screenKeptAwake) unawaited(widget.screenAwake.setAwake(false));
    final preparedSession = _preparedSession;
    if (preparedSession != null) {
      unawaited(preparedSession.dispose());
      super.dispose();
      return;
    }
    final synchronizer = _synchronizer;
    if (synchronizer != null) {
      unawaited(synchronizer.dispose());
    } else {
      unawaited(_audioPlayer?.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stageTheme = practiceStageTheme(Theme.of(context));

    return Theme(
      data: stageTheme,
      child: Builder(
        builder: (stageContext) => Scaffold(body: _buildBody(stageContext)),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loadError != null) {
      return const Center(child: Text('Unable to load practice audio.'));
    }

    final controller = _controller;
    final synchronizer = _synchronizer;
    if (!_isLoaded || controller == null || synchronizer == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final state = controller.state;
    final timeline = _timeline!;
    final analyzedTitle = widget.analyzedSession?.title;
    final identity = analyzedTitle == null
        ? null
        : SongIdentity.fromFileName(analyzedTitle);
    final displayTimeline = ChordTransposition.timelineForCapo(
      timeline,
      _capoFret,
    );
    final songChords = ChordTransposition.songChords(
      timeline,
      capoFret: _capoFret,
    );
    final isBeforePlayback = controller.position == Duration.zero;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          PracticeSheetHeader(
            title: identity?.title ?? 'Practice sheet',
            subtitle: _headerSubtitle(identity?.artist),
            status: synchronizer.status,
            loopRange: _loopRangeLabel(synchronizer),
            isLooping: synchronizer.loop?.enabled == true,
            onSetLoopStart: () =>
                synchronizer.setLoopStart(controller.position),
            onSetLoopEnd: () => synchronizer.setLoopEnd(controller.position),
            onToggleLoop: () {
              if (synchronizer.loop?.enabled == true) {
                synchronizer.disableLoop();
              } else {
                synchronizer.enableLoop();
              }
            },
            onClearLoop: synchronizer.clearLoop,
            capoFret: _capoFret,
            onCapoPressed: () => _showCapoSettings(timeline),
            onSimplifyPressed: () {
              setState(() {
                _capoFret = ChordTransposition.recommendedCapo(timeline);
              });
            },
          ),
          if (state.isMusicOnly)
            const MusicOnlyChordFocus()
          else
            ChordDiagramStrip(
              previousChord: state.previousChord == null
                  ? null
                  : ChordTransposition.forCapo(state.previousChord!, _capoFret),
              currentChord: ChordTransposition.forCapo(
                state.currentChord,
                _capoFret,
              ),
              nextChord: state.nextChord == null
                  ? null
                  : ChordTransposition.forCapo(state.nextChord!, _capoFret),
              progression: isBeforePlayback
                  ? songChords
                  : state.chordProgression
                        .map(
                          (chord) =>
                              ChordTransposition.forCapo(chord, _capoFret),
                        )
                        .toList(),
              chordProgress: state.chordProgress,
              chordStart: state.currentChordStart,
              chordBeats: PracticeScreen.showBeatSegments
                  ? state.chordBeats
                  : const [],
              playbackTime: state.playbackTime,
              showAllChords: isBeforePlayback,
            ),
          // No rule between the chords and the lyrics, just a little air.
          const SizedBox(height: 12),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    key: const ValueKey('lyricsSection'),
                    color: PracticeStageColors.background,
                    child: state.isMusicOnly
                        ? MusicOnlyLyrics(state: state)
                        : SongSheetLyrics(
                            timeline: displayTimeline,
                            playbackTime: state.playbackTime,
                            isPlaying:
                                synchronizer.status ==
                                PracticePlaybackStatus.playing,
                            speed: synchronizer.speed,
                          ),
                  ),
                ),
                // Vocal volume, right above the speed button and centred on
                // it (the player bar's 40 pt side padding, 56 pt button).
                if (_showVocalControl)
                  Positioned(
                    right: 40,
                    bottom: 12,
                    width: VocalLevelControl.expandedWidth,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: 1,
                      child: VocalLevelControl(
                        level: _audioPlayer!.vocalLevel,
                        onChanged: _setVocalLevel,
                        onChangeEnd: _keepVocalLevel,
                        ready: _audioPlayer!.supportsVocalLevel,
                        downloadProgress: _vocalDownload,
                        onGetTracks: _getVocalTracks,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          PracticeTransportBar(
            status: synchronizer.status,
            position:
                controller.position.inMicroseconds /
                Duration.microsecondsPerSecond,
            maximumPosition: _maximumPosition,
            speed: synchronizer.speed,
            canGoPrevious: synchronizer.canSeekToPreviousBar,
            canGoNext: synchronizer.canSeekToNextBar,
            onPrevious: () => _runAudioAction(() async {
              await synchronizer.seekToPreviousBar();
            }),
            onPlayPause: () => _runAudioAction(
              synchronizer.status == PracticePlaybackStatus.playing
                  ? synchronizer.pause
                  : synchronizer.play,
            ),
            onNext: () => _runAudioAction(() async {
              await synchronizer.seekToNextBar();
            }),
            onSeek: _seek,
            onSpeedChanged: _setSpeed,
          ),
        ],
      ),
    );
  }

  Future<void> _showCapoSettings(SharedTimeline timeline) async {
    final result = await showCapoSettingsSheet(
      context,
      timeline: timeline,
      currentFret: _capoFret,
    );
    if (result != null && mounted) setState(() => _capoFret = result);
  }

  /// The artist sits under the title and never scrolls, followed by the tempo.
  String _headerSubtitle(String? artist) {
    final timeline = _timeline;
    final tempo = timeline == null
        ? '—'
        : '${timeline.bpm.toStringAsFixed(0)} BPM · '
              '${timeline.beatsPerBar}/4';
    return artist == null ? tempo : '$artist · $tempo';
  }
}
