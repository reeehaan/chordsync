import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:vocal_mix/vocal_mix.dart';

import 'practice_audio_player.dart';
import 'practice_playback_speeds.dart';
import 'practice_playback_status.dart';

/// The two vocal tracks playing locked together (the native engine on iOS).
abstract interface class VocalTrackEngine {
  Duration get duration;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> setVocalVolume(double volume);
  Future<VocalMixState> state();
  Future<void> dispose();
}

typedef VocalTrackEngineOpener =
    Future<VocalTrackEngine> Function({
      required File instrumental,
      required File vocals,
    });

/// Plays a song whose vocals can be turned up and down.
///
/// It starts on the song's own file, exactly as before. The first time the
/// vocals are lowered it moves, at the same spot, to the instrumental and
/// vocal tracks played locked together, and stays on them. A song saved with
/// the vocals lowered starts on the tracks.
class VocalMixPracticeAudioPlayer implements PracticeAudioPlayer {
  VocalMixPracticeAudioPlayer({
    required this._original,
    this._vocalsFile,
    this._instrumentalFile,
    double initialVocalLevel = 1,
    this.startOnTracks = false,
    VocalTrackEngineOpener? openEngine,
    this.pollInterval = const Duration(milliseconds: 50),
  }) : _vocalLevel = initialVocalLevel.clamp(0, 1).toDouble(),
       _openEngine = openEngine ?? _openNativeEngine {
    _originalPositions = _original.positionStream.listen((position) {
      if (!_onTracks) _emitPosition(position);
    });
    _originalStatuses = _original.statusStream.listen((status) {
      if (!_onTracks) _setStatus(status);
    });
  }

  File? _vocalsFile;
  File? _instrumentalFile;

  /// The song has no file of its own on the phone (it was saved from the
  /// library as its two tracks): play the tracks from the start and never
  /// touch the song-file player.
  final bool startOnTracks;

  /// Whether the song-file player was loaded (not for a tracks-only song).
  bool _originalLoaded = false;

  /// How often the tracks' position is read while they play.
  final Duration pollInterval;

  final PracticeAudioPlayer _original;
  final VocalTrackEngineOpener _openEngine;
  late final StreamSubscription<Duration> _originalPositions;
  late final StreamSubscription<PracticePlaybackStatus> _originalStatuses;
  final _positions = StreamController<Duration>.broadcast();
  final _statuses = StreamController<PracticePlaybackStatus>.broadcast();

  VocalTrackEngine? _engine;
  Future<void>? _switching;
  bool _onTracks = false;
  Timer? _poll;
  bool _polling = false;
  bool _disposed = false;

  double _vocalLevel;
  double _speed = PracticePlaybackSpeeds.defaultSpeed;
  Duration _position = Duration.zero;
  PracticePlaybackStatus _status = PracticePlaybackStatus.loading;

  /// True once playback has moved to the vocal tracks.
  @visibleForTesting
  bool get onTracks => _onTracks;

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<PracticePlaybackStatus> get statusStream => _statuses.stream;

  @override
  Duration get position => _onTracks ? _position : _original.position;

  @override
  Duration? get duration => _original.duration ?? _engine?.duration;

  @override
  PracticePlaybackStatus get status => _status;

  @override
  double get speed => _speed;

  /// Only once the song's two tracks are on the phone.
  @override
  bool get supportsVocalLevel =>
      _vocalsFile != null && _instrumentalFile != null;

  @override
  bool get canAddVocalTracks => !_onTracks && !_disposed;

  @override
  Future<bool> addVocalTracks({
    required File vocals,
    required File instrumental,
  }) async {
    if (_onTracks || _disposed) return false;
    _vocalsFile = vocals;
    _instrumentalFile = instrumental;
    // A level chosen before the tracks arrived takes effect now.
    if (_vocalLevel < 1) await _switchToTracks();
    return true;
  }

  @override
  double get vocalLevel => _vocalLevel;

  @override
  Future<void> load() async {
    if (startOnTracks && supportsVocalLevel) {
      await _switchToTracks();
      return;
    }
    await _original.load();
    _originalLoaded = true;
    _setStatus(_original.status);
    if (_vocalLevel < 1 && supportsVocalLevel) await _switchToTracks();
  }

  @override
  Future<void> play() async {
    if (!_onTracks) return _original.play();
    await _engine!.play();
    _setStatus(PracticePlaybackStatus.playing);
  }

  @override
  Future<void> pause() async {
    if (!_onTracks) return _original.pause();
    await _engine!.pause();
    _setStatus(PracticePlaybackStatus.paused);
  }

  @override
  Future<void> seek(Duration position) async {
    if (!_onTracks) return _original.seek(position);
    await _engine!.seek(position);
    _emitPosition(position);
    final end = duration;
    if (end != null && position >= end) {
      _setStatus(PracticePlaybackStatus.completed);
    } else if (_status == PracticePlaybackStatus.completed) {
      _setStatus(PracticePlaybackStatus.paused);
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (!PracticePlaybackSpeeds.isSupported(speed)) {
      throw ArgumentError.value(speed, 'speed', 'Unsupported practice speed');
    }
    _speed = speed;
    await _original.setSpeed(speed);
    await _engine?.setSpeed(speed);
  }

  @override
  Future<void> setVocalLevel(double level) async {
    _vocalLevel = level.clamp(0, 1).toDouble();
    if (!supportsVocalLevel) return;
    if (!_onTracks && _vocalLevel < 1) await _switchToTracks();
    await _engine?.setVocalVolume(_vocalLevel);
  }

  /// Moves playback from the song file to the tracks at the same spot,
  /// keeping it playing or paused. Only ever happens once.
  Future<void> _switchToTracks() =>
      _switching ??= _doSwitch().catchError((Object error) {
        _switching = null; // Let a later attempt try again.
        throw error;
      });

  Future<void> _doSwitch() async {
    final engine = await _openEngine(
      instrumental: _instrumentalFile!,
      vocals: _vocalsFile!,
    );
    if (_disposed) {
      await engine.dispose();
      return;
    }
    _engine = engine;
    await engine.setSpeed(_speed);
    await engine.setVocalVolume(_vocalLevel);

    // A tracks-only song starts at the top, paused, like any loaded song.
    final at = _originalLoaded ? _original.position : Duration.zero;
    final wasPlaying =
        _originalLoaded && _original.status == PracticePlaybackStatus.playing;
    final wasCompleted =
        _originalLoaded && _original.status == PracticePlaybackStatus.completed;
    await engine.seek(at);
    // From here the song file's own events are ignored.
    _onTracks = true;
    _position = at;
    if (wasPlaying) {
      await _original.pause();
      await engine.play();
    }
    _setStatus(
      wasPlaying
          ? PracticePlaybackStatus.playing
          : wasCompleted
          ? PracticePlaybackStatus.completed
          : PracticePlaybackStatus.paused,
    );
    _poll = Timer.periodic(pollInterval, (_) => _readTracks());
  }

  Future<void> _readTracks() async {
    final engine = _engine;
    if (engine == null || _polling || _disposed) return;
    _polling = true;
    try {
      final state = await engine.state();
      if (_disposed) return;
      if (state.completed) {
        _emitPosition(duration ?? state.position);
        _setStatus(PracticePlaybackStatus.completed);
      } else {
        if (state.playing) _emitPosition(state.position);
        // A phone call or unplugged headphones pause the engine itself.
        if (!state.playing && _status == PracticePlaybackStatus.playing) {
          _emitPosition(state.position);
          _setStatus(PracticePlaybackStatus.paused);
        }
      }
    } on Object catch (error) {
      debugPrint('Vocal tracks could not be read: $error');
    } finally {
      _polling = false;
    }
  }

  void _emitPosition(Duration position) {
    _position = position;
    if (!_positions.isClosed) _positions.add(position);
  }

  void _setStatus(PracticePlaybackStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _poll?.cancel();
    await _originalPositions.cancel();
    await _originalStatuses.cancel();
    await _original.dispose();
    await _engine?.dispose();
    await _positions.close();
    await _statuses.close();
  }
}

Future<VocalTrackEngine> _openNativeEngine({
  required File instrumental,
  required File vocals,
}) async => _NativeVocalTrackEngine(
  await VocalMixPlayer.open(
    instrumentalPath: instrumental.path,
    vocalsPath: vocals.path,
  ),
);

class _NativeVocalTrackEngine implements VocalTrackEngine {
  _NativeVocalTrackEngine(this._player);

  final VocalMixPlayer _player;

  @override
  Duration get duration => _player.duration;

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  @override
  Future<void> setVocalVolume(double volume) => _player.setVocalVolume(volume);

  @override
  Future<VocalMixState> state() => _player.state();

  @override
  Future<void> dispose() => _player.dispose();
}
