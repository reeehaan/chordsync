import 'dart:io';

import 'package:flutter/services.dart';

/// What the native player reports when asked.
class VocalMixState {
  const VocalMixState({
    required this.position,
    required this.playing,
    required this.completed,
  });

  final Duration position;
  final bool playing;
  final bool completed;
}

/// A song's instrumental and vocal tracks played locked together on iOS's
/// audio engine, with the vocal volume adjustable. iOS only: check
/// [isSupported] first.
class VocalMixPlayer {
  VocalMixPlayer._(this._id, this.duration);

  static const _channel = MethodChannel('chordsync/vocal_mix');

  /// Only iOS has the native player.
  static bool get isSupported => Platform.isIOS;

  final int _id;

  /// The length of the shorter track.
  final Duration duration;

  bool _disposed = false;

  /// Opens both tracks. Throws a [PlatformException] if either can't be read.
  static Future<VocalMixPlayer> open({
    required String instrumentalPath,
    required String vocalsPath,
  }) async {
    final reply = await _channel.invokeMapMethod<String, Object?>('create', {
      'instrumental': instrumentalPath,
      'vocals': vocalsPath,
    });
    return VocalMixPlayer._(
      reply!['id']! as int,
      Duration(milliseconds: reply['durationMs']! as int),
    );
  }

  Future<void> play() => _call('play');

  Future<void> pause() => _call('pause');

  Future<void> seek(Duration position) =>
      _call('seek', {'ms': position.inMilliseconds});

  /// Playback speed; pitch stays the same.
  Future<void> setSpeed(double speed) => _call('setSpeed', {'speed': speed});

  /// 0 mutes the vocals, 1 is as recorded. The instrumental is unchanged.
  Future<void> setVocalVolume(double volume) =>
      _call('setVocalVolume', {'volume': volume});

  Future<VocalMixState> state() async {
    final reply = await _channel.invokeMapMethod<String, Object?>('state', {
      'id': _id,
    });
    return VocalMixState(
      position: Duration(milliseconds: reply!['positionMs']! as int),
      playing: reply['playing']! as bool,
      completed: reply['completed']! as bool,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _call('dispose');
  }

  Future<void> _call(String method, [Map<String, Object?> args = const {}]) =>
      _channel.invokeMethod<void>(method, {'id': _id, ...args});
}
