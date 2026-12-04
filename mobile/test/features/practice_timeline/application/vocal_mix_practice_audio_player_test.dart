import 'dart:io';

import 'package:chordsync/features/practice_timeline/application/practice_playback_status.dart';
import 'package:chordsync/features/practice_timeline/application/vocal_mix_practice_audio_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocal_mix/vocal_mix.dart';

import '../fakes/fake_practice_audio_player.dart';

class FakeEngine implements VocalTrackEngine {
  final calls = <String>[];
  Duration position = Duration.zero;
  bool playing = false;
  bool completed = false;
  double volume = 1;
  double speed = 1;
  bool disposed = false;

  @override
  Duration get duration => const Duration(seconds: 9);

  @override
  Future<void> play() async {
    calls.add('play');
    playing = true;
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    playing = false;
  }

  @override
  Future<void> seek(Duration to) async {
    calls.add('seek ${to.inMilliseconds}');
    position = to;
  }

  @override
  Future<void> setSpeed(double value) async {
    calls.add('speed $value');
    speed = value;
  }

  @override
  Future<void> setVocalVolume(double value) async {
    calls.add('volume $value');
    volume = value;
  }

  @override
  Future<VocalMixState> state() async =>
      VocalMixState(position: position, playing: playing, completed: completed);

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late FakePracticeAudioPlayer original;
  late FakeEngine engine;
  late int opens;

  VocalMixPracticeAudioPlayer make({double level = 1}) =>
      VocalMixPracticeAudioPlayer(
        original: original,
        vocalsFile: File('vocals.mp3'),
        instrumentalFile: File('instrumental.mp3'),
        initialVocalLevel: level,
        pollInterval: const Duration(milliseconds: 10),
        openEngine: ({required instrumental, required vocals}) async {
          opens++;
          return engine;
        },
      );

  setUp(() {
    original = FakePracticeAudioPlayer();
    engine = FakeEngine();
    opens = 0;
  });

  test('at full vocals the song plays from its own file', () async {
    final player = make();
    await player.load();
    await player.play();
    expect(player.supportsVocalLevel, isTrue);
    expect(original.isPlaying, isTrue);
    expect(opens, 0);
    await player.dispose();
  });

  test('lowering the vocals moves to the tracks at the same spot', () async {
    final player = make();
    await player.load();
    await player.play();
    await pumpEventQueue();
    final statuses = <PracticePlaybackStatus>[];
    player.statusStream.listen(statuses.add);
    original.emit(const Duration(seconds: 3));

    await player.setVocalLevel(0.4);
    await pumpEventQueue();

    expect(player.onTracks, isTrue);
    expect(original.isPlaying, isFalse, reason: 'song file paused');
    expect(engine.calls, [
      'speed 1.0',
      'volume 0.4',
      'seek 3000',
      'play',
      'volume 0.4',
    ]);
    expect(player.position, const Duration(seconds: 3));
    expect(player.status, PracticePlaybackStatus.playing);
    expect(
      statuses.where((s) => s == PracticePlaybackStatus.paused),
      isEmpty,
      reason: 'the hand-over does not look like a pause',
    );
    await player.dispose();
  });

  test('a paused song stays paused when moving to the tracks', () async {
    final player = make();
    await player.load();
    original.emit(const Duration(seconds: 2));
    await player.setVocalLevel(0);
    expect(engine.calls, isNot(contains('play')));
    expect(player.status, PracticePlaybackStatus.paused);
    await player.dispose();
  });

  test('it moves only once and then just changes the volume', () async {
    final player = make();
    await player.load();
    await player.setVocalLevel(0.5);
    await player.setVocalLevel(0.2);
    await player.setVocalLevel(1);
    expect(opens, 1);
    expect(engine.volume, 1);
    expect(player.onTracks, isTrue, reason: 'stays on the tracks');
    await player.dispose();
  });

  test('a song saved with lowered vocals starts on the tracks', () async {
    final player = make(level: 0.3);
    await player.load();
    expect(player.onTracks, isTrue);
    expect(engine.volume, 0.3);
    await player.dispose();
  });

  test('on the tracks, controls go to the engine', () async {
    final player = make();
    await player.load();
    await player.setVocalLevel(0.5);
    engine.calls.clear();

    await player.play();
    await player.seek(const Duration(seconds: 5));
    await player.setSpeed(0.75);
    await player.pause();

    expect(engine.calls, ['play', 'seek 5000', 'speed 0.75', 'pause']);
    expect(original.speedCalls, [0.75], reason: 'kept in step for later');
    expect(original.seekCalls, isEmpty);
    await player.dispose();
  });

  test('the tracks report their position while playing', () async {
    final player = make();
    final positions = <Duration>[];
    player.positionStream.listen(positions.add);
    await player.load();
    await player.setVocalLevel(0.5);
    await player.play();
    engine.position = const Duration(milliseconds: 1500);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(positions.last, const Duration(milliseconds: 1500));
    await player.dispose();
  });

  test('the end of the tracks completes the song', () async {
    final player = make();
    await player.load();
    await player.setVocalLevel(0.5);
    await player.play();
    engine
      ..playing = false
      ..completed = true;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(player.status, PracticePlaybackStatus.completed);
    await player.dispose();
  });

  test('an interruption that pauses the engine shows as paused', () async {
    final player = make();
    await player.load();
    await player.setVocalLevel(0.5);
    await player.play();
    engine.playing = false;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(player.status, PracticePlaybackStatus.paused);
    await player.dispose();
  });

  test('if the tracks fail to open, the song file keeps playing', () async {
    var attempts = 0;
    final player = VocalMixPracticeAudioPlayer(
      original: original,
      vocalsFile: File('v.mp3'),
      instrumentalFile: File('i.mp3'),
      openEngine: ({required instrumental, required vocals}) async {
        attempts++;
        throw StateError('bad file');
      },
    );
    await player.load();
    await player.play();
    await expectLater(player.setVocalLevel(0.5), throwsStateError);
    expect(player.onTracks, isFalse);
    expect(original.isPlaying, isTrue);
    await expectLater(player.setVocalLevel(0.4), throwsStateError);
    expect(attempts, 2, reason: 'a later try is allowed');
    await player.dispose();
  });

  test('disposing closes both players', () async {
    final player = make();
    await player.load();
    await player.setVocalLevel(0.5);
    await player.dispose();
    expect(original.disposed, isTrue);
    expect(engine.disposed, isTrue);
  });

  group('tracks added during practice', () {
    VocalMixPracticeAudioPlayer bare() => VocalMixPracticeAudioPlayer(
      original: original,
      pollInterval: const Duration(milliseconds: 10),
      openEngine: ({required instrumental, required vocals}) async {
        opens++;
        return engine;
      },
    );

    test('without tracks it plays the song file and offers none', () async {
      final player = bare();
      await player.load();
      expect(player.supportsVocalLevel, isFalse);
      expect(player.canAddVocalTracks, isTrue);
      await player.setVocalLevel(0.3);
      expect(opens, 0, reason: 'nothing to switch to yet');
      await player.dispose();
    });

    test('added tracks take over at the same spot, still playing', () async {
      final player = bare();
      await player.load();
      await player.play();
      original.emit(const Duration(seconds: 4));

      final added = await player.addVocalTracks(
        vocals: File('v.mp3'),
        instrumental: File('i.mp3'),
      );
      expect(added, isTrue);
      expect(player.supportsVocalLevel, isTrue);
      expect(opens, 0, reason: 'still at full vocals: no switch yet');

      await player.setVocalLevel(0.5);
      expect(player.onTracks, isTrue);
      expect(engine.calls, containsAllInOrder(['seek 4000', 'play']));
      expect(player.canAddVocalTracks, isFalse);
      await player.dispose();
    });

    test(
      'a level chosen before the tracks arrived applies on arrival',
      () async {
        final player = bare();
        await player.load();
        await player.setVocalLevel(0.2);
        await player.addVocalTracks(
          vocals: File('v.mp3'),
          instrumental: File('i.mp3'),
        );
        expect(player.onTracks, isTrue);
        expect(engine.volume, 0.2);
        await player.dispose();
      },
    );
  });

  test('a song saved as its tracks starts on them, at the top', () async {
    final player = VocalMixPracticeAudioPlayer(
      original: original,
      vocalsFile: File('v.mp3'),
      instrumentalFile: File('i.mp3'),
      startOnTracks: true,
      pollInterval: const Duration(milliseconds: 10),
      openEngine: ({required instrumental, required vocals}) async {
        opens++;
        return engine;
      },
    );
    await player.load();
    expect(player.onTracks, isTrue);
    expect(
      original.status,
      PracticePlaybackStatus.loading,
      reason: 'the song-file player is never loaded',
    );
    expect(player.status, PracticePlaybackStatus.paused);
    expect(player.position, Duration.zero);
    expect(player.duration, engine.duration);
    expect(engine.calls, containsAllInOrder(['volume 1.0', 'seek 0']));
    expect(engine.calls, isNot(contains('play')));
    await player.play();
    expect(engine.playing, isTrue);
    await player.dispose();
  });
}
