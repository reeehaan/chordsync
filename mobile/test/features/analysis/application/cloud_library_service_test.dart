import 'dart:io';

import 'package:chordsync/features/analysis/application/analyzed_practice_session.dart';
import 'package:chordsync/features/analysis/application/cloud_library_controller.dart';
import 'package:chordsync/features/analysis/application/cloud_library_service.dart';
import 'package:chordsync/features/analysis/data/analysis_client_errors.dart';
import 'package:chordsync/features/analysis/data/analyzed_session_library.dart';
import 'package:chordsync/features/analysis/data/cloud_library_api.dart';
import 'package:chordsync/features/practice_timeline/data/shared_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '659a6b1b-5e85-4f7f-8c9e-acfa420db980';

class _FakeApi implements CloudLibraryApi {
  final calls = <String>[];
  CloudAudioLink link = const CloudAudioLink(
    url: 'https://bucket.invalid/audio.mp3?sig=1',
    expiresInSeconds: 600,
    fileType: 'mp3',
  );
  Object? timelineError;
  List<CloudSong> mineSongs = [];

  Set<String> songsWithTracks = {};

  @override
  Future<List<CloudSong>> listSongs() async => [
    if (songsWithTracks.contains(_id))
      CloudSong(
        jobId: _id,
        title: 'Sudu Gawuma - La Signore',
        createdAt: DateTime.utc(2026),
        hasVocalTracks: true,
      )
    else
      _song(),
  ];

  @override
  Future<List<CloudSong>> listMySongs() async => mineSongs;

  @override
  Future<SharedTimeline> getSongTimeline(
    String jobId, {
    bool mine = false,
  }) async {
    calls.add(mine ? 'timeline-mine' : 'timeline');
    if (timelineError != null) throw timelineError!;
    return _timeline();
  }

  @override
  Future<CloudAudioLink> getSongAudioLink(
    String jobId, {
    bool mine = false,
  }) async {
    calls.add(mine ? 'audio-mine' : 'audio');
    return link;
  }

  Object? vocalTracksError;

  /// The own-songs route doesn't know this song (it's a library song).
  bool mineSongNotFound = false;

  @override
  Future<VocalTrackLinks> getVocalTrackLinks(
    String jobId, {
    bool mine = false,
  }) async {
    calls.add(mine ? 'vocal-tracks-mine' : 'vocal-tracks');
    if (mine && mineSongNotFound) {
      throw const AnalysisApiException(
        statusCode: 404,
        code: 'song_not_found',
        message: 'not yours',
      );
    }
    if (vocalTracksError != null) throw vocalTracksError!;
    return const VocalTrackLinks(
      vocals: CloudAudioLink(
        url: 'https://bucket.invalid/vocals.mp3?sig=1',
        expiresInSeconds: 600,
        fileType: 'mp3',
      ),
      instrumental: CloudAudioLink(
        url: 'https://bucket.invalid/instrumental.mp3?sig=1',
        expiresInSeconds: 600,
        fileType: 'mp3',
      ),
    );
  }
}

class _FakeDownloader implements AudioDownloader {
  Object? error;

  /// Fail only downloads whose link contains this.
  String? failOn;
  final urls = <String>[];

  @override
  Future<void> download(
    String url,
    String destination, {
    void Function(double progress)? onProgress,
  }) async {
    urls.add(url);
    onProgress?.call(0.5);
    await File(destination).writeAsBytes([1, 2, 3]);
    if (error != null && (failOn == null || url.contains(failOn!))) {
      throw error!;
    }
  }
}

void main() {
  late Directory documents;
  late _FakeApi api;
  late _FakeDownloader downloader;
  late LocalAnalyzedSessionLibrary library;
  late CloudLibraryService service;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('chordsync-cloud-test-');
    api = _FakeApi();
    downloader = _FakeDownloader();
    library = LocalAnalyzedSessionLibrary(
      documentsDirectory: () async => documents,
    );
    service = CloudLibraryService(
      api: api,
      library: library,
      downloader: downloader,
      documentsDirectory: () async => documents,
    );
  });

  tearDown(() => documents.deleteSync(recursive: true));

  test(
    'downloads the audio and saves the song like one analysed here',
    () async {
      final progress = <double>[];

      final session = await service.download(_song(), onProgress: progress.add);

      expect(session.job.jobId, _id);
      expect(session.title, 'Sudu Gawuma - La Signore');
      expect(
        session.audioFile.path,
        '${documents.path}/imported_audio/cloud-$_id.mp3',
      );
      expect(await session.audioFile.readAsBytes(), [1, 2, 3]);
      expect(progress, [0.5]);
      // The audio comes from the link, and a partial file is never left behind.
      expect(downloader.urls.single, startsWith('https://bucket.invalid/'));
      expect(File('${session.audioFile.path}.part').existsSync(), isFalse);
      // It is now in the saved songs, found again after a reload.
      final saved = await library.load();
      expect(saved.single.job.jobId, _id);
      expect(saved.single.audioFile.existsSync(), isTrue);
    },
  );

  test('a song of your own is fetched from your own routes', () async {
    final own = CloudSong(
      jobId: _id,
      title: 'Payphone - Maroon 5',
      createdAt: DateTime.utc(2026, 10, 28),
      mine: true,
    );

    await service.download(own);

    expect(api.calls, ['timeline-mine', 'audio-mine']);
  });

  test('your own analyses are brought onto a new phone, once', () async {
    api.mineSongs = [
      CloudSong(
        jobId: _id,
        title: 'Payphone - Maroon 5',
        createdAt: DateTime.utc(2026, 10, 28),
        mine: true,
      ),
    ];
    final cloud = CloudLibraryController(service: service, syncMine: true);
    addTearDown(cloud.dispose);

    await cloud.refresh();
    expect((await library.load()).map((s) => s.job.jobId), [_id]);
    expect(api.calls, ['timeline-mine', 'audio-mine']);

    await cloud.refresh(); // already on the phone: nothing more is fetched
    expect(api.calls, ['timeline-mine', 'audio-mine']);
  });

  test('asks for the small timeline before the large audio', () async {
    await service.download(_song());
    expect(api.calls, ['timeline', 'audio']);
  });

  test('a failed download leaves no file and no saved song', () async {
    downloader.error = const SocketException('offline');

    await expectLater(
      service.download(_song()),
      throwsA(isA<SocketException>()),
    );

    expect(Directory('${documents.path}/imported_audio').listSync(), isEmpty);
    expect(await library.load(), isEmpty);
  });

  test('a failed timeline fetch downloads nothing', () async {
    api.timelineError = const SocketException('offline');

    await expectLater(
      service.download(_song()),
      throwsA(isA<SocketException>()),
    );

    expect(downloader.urls, isEmpty);
  });

  test('refuses an id that could escape the app folder', () async {
    for (final bad in ['../../etc/passwd', 'a/b', 'short', 'x' * 80, '']) {
      await expectLater(
        service.download(_song(id: bad)),
        throwsA(isA<FormatException>()),
        reason: bad,
      );
    }
    expect(api.calls, isEmpty);
  });

  test('an unknown file type falls back to mp3', () async {
    api.link = const CloudAudioLink(
      url: 'https://bucket.invalid/a?sig=1',
      expiresInSeconds: 600,
      fileType: '../../evil',
    );

    final session = await service.download(_song());

    expect(session.audioFile.path, endsWith('cloud-$_id.mp3'));
  });

  group('vocal tracks', () {
    Future<AnalyzedPracticeSession> saved() async => service.download(_song());

    test('downloads both tracks next to the song and saves them', () async {
      final song = await saved();
      final progress = <double>[];

      final updated = await service.downloadVocalTracks(
        song,
        onProgress: progress.add,
      );

      final folder = '${documents.path}/imported_audio';
      expect(updated.vocalsFile!.path, '$folder/cloud-$_id-vocals.mp3');
      expect(
        updated.instrumentalFile!.path,
        '$folder/cloud-$_id-instrumental.mp3',
      );
      expect(updated.vocalsFile!.existsSync(), isTrue);
      expect(updated.instrumentalFile!.existsSync(), isTrue);
      expect(progress, [0.25, 0.75], reason: 'half the bar per track');
      expect(api.calls.last, 'vocal-tracks');
      expect(downloader.urls.skip(1), [
        startsWith('https://bucket.invalid/vocals.mp3'),
        startsWith('https://bucket.invalid/instrumental.mp3'),
      ]);
      expect(
        Directory(folder).listSync().where((f) => f.path.endsWith('.part')),
        isEmpty,
      );

      final reloaded = (await library.load()).single;
      expect(reloaded.hasVocalTracks, isTrue);
    });

    test('a song of your own uses your own route', () async {
      final song = await saved();
      await service.downloadVocalTracks(song, mine: true);
      expect(api.calls.last, 'vocal-tracks-mine');
    });

    test('if one track fails, neither is kept', () async {
      final song = await saved();
      downloader
        ..error = const SocketException('offline')
        ..failOn = 'instrumental';

      await expectLater(
        service.downloadVocalTracks(song),
        throwsA(isA<SocketException>()),
      );

      final left = Directory(
        '${documents.path}/imported_audio',
      ).listSync().map((f) => f.path.split('/').last).toList();
      expect(left, ['cloud-$_id.mp3'], reason: 'only the song itself');
      expect((await library.load()).single.hasVocalTracks, isFalse);
    });

    test('a song with no tracks in the cloud passes the reason on', () async {
      final song = await saved();
      api.vocalTracksError = const AnalysisApiException(
        statusCode: 404,
        code: 'vocal_tracks_not_found',
        message: 'none',
      );
      await expectLater(
        service.downloadVocalTracks(song),
        throwsA(
          isA<AnalysisApiException>().having(
            (e) => e.code,
            'code',
            'vocal_tracks_not_found',
          ),
        ),
      );
      expect(downloader.urls, hasLength(1), reason: 'nothing more fetched');
    });

    test(
      'after analysis the song gets its tracks and keeps its file',
      () async {
        final song = await saved();
        final progress = <double>[];

        final updated = await service.addVocalTracksAfterAnalysis(
          song,
          onProgress: progress.add,
        );

        expect(updated.hasVocalTracks, isTrue);
        expect(updated.audioFile.path, song.audioFile.path);
        expect(api.calls.last, 'vocal-tracks-mine', reason: 'own song first');
        expect(progress, [0.25, 0.75]);
        expect((await library.load()).single.hasVocalTracks, isTrue);
      },
    );

    test(
      'after analysis, a song with no tracks comes back unchanged',
      () async {
        final song = await saved();
        api.vocalTracksError = const AnalysisApiException(
          statusCode: 404,
          code: 'vocal_tracks_not_found',
          message: 'none',
        );
        final updated = await service.addVocalTracksAfterAnalysis(song);
        expect(updated, same(song));
      },
    );

    test('after analysis, being offline never throws', () async {
      final song = await saved();
      api.vocalTracksError = const SocketException('offline');
      expect(await service.addVocalTracksAfterAnalysis(song), same(song));
      api.vocalTracksError = null;
      downloader
        ..error = const SocketException('dropped')
        ..failOn = 'instrumental';
      expect(await service.addVocalTracksAfterAnalysis(song), same(song));
      expect(
        Directory(
          '${documents.path}/imported_audio',
        ).listSync().map((f) => f.path.split('/').last),
        ['cloud-$_id.mp3'],
        reason: 'no half-downloaded tracks left behind',
      );
    });

    test('asking the cloud finds a song the list missed', () async {
      final controller = CloudLibraryController(service: service);
      expect(controller.hasVocalTracks(_id), isFalse);

      expect(await controller.checkVocalTracks(_id), isTrue);
      expect(controller.hasVocalTracks(_id), isTrue);
      expect(api.calls, ['vocal-tracks-mine'], reason: 'own songs first');
      controller.dispose();
    });

    test('a library song is found through the library route', () async {
      api.mineSongNotFound = true;
      final controller = CloudLibraryController(service: service);
      expect(await controller.checkVocalTracks(_id), isTrue);
      expect(api.calls, ['vocal-tracks-mine', 'vocal-tracks']);
      controller.dispose();
    });

    test('a song without tracks is asked about only once', () async {
      api.vocalTracksError = const AnalysisApiException(
        statusCode: 404,
        code: 'vocal_tracks_not_found',
        message: 'none',
      );
      final controller = CloudLibraryController(service: service);
      expect(await controller.checkVocalTracks(_id), isFalse);
      expect(await controller.checkVocalTracks(_id), isFalse);
      expect(api.calls, ['vocal-tracks-mine']);
      controller.dispose();
    });

    test('being offline is not remembered as "no tracks"', () async {
      api.vocalTracksError = const SocketException('offline');
      final controller = CloudLibraryController(service: service);
      expect(await controller.checkVocalTracks(_id), isFalse);
      api.vocalTracksError = null;
      expect(await controller.checkVocalTracks(_id), isTrue);
      controller.dispose();
    });

    test('the cloud list tells the app which songs have tracks', () async {
      final controller = CloudLibraryController(service: service);
      api.songsWithTracks = {_id};
      await controller.refresh();
      expect(controller.hasVocalTracks(_id), isTrue);
      expect(
        controller.hasVocalTracks('11111111-2222-4333-8444-555555555555'),
        isFalse,
      );
      controller.dispose();
    });
  });

  group('saving a song that has vocal tracks', () {
    CloudSong withTracks({bool mine = false}) => CloudSong(
      jobId: _id,
      title: 'Sudu Gawuma - La Signore',
      createdAt: DateTime.utc(2026),
      hasVocalTracks: true,
      mine: mine,
    );

    CloudLibraryService onIos() => CloudLibraryService(
      api: api,
      library: library,
      downloader: downloader,
      documentsDirectory: () async => documents,
      tracksPlayable: true,
    );

    test('downloads the two tracks instead of the song file', () async {
      final progress = <double>[];
      final session = await onIos().download(
        withTracks(),
        onProgress: progress.add,
      );

      expect(api.calls, containsAll(['timeline', 'vocal-tracks']));
      expect(api.calls, isNot(contains('audio')), reason: 'no song file');
      expect(downloader.urls, hasLength(2));
      final folder = '${documents.path}/imported_audio';
      expect(
        Directory(folder).listSync().map((f) => f.path.split('/').last).toSet(),
        {'cloud-$_id-vocals.mp3', 'cloud-$_id-instrumental.mp3'},
      );
      expect(session.hasVocalTracks, isTrue);
      expect(session.playsFromTracksOnly, isTrue);
      expect(session.audioFile.path, session.instrumentalFile!.path);
      expect(progress, [0.25, 0.75]);

      final saved = (await library.load()).single;
      expect(saved.playsFromTracksOnly, isTrue);
    });

    test('your own song uses your own routes', () async {
      await onIos().download(withTracks(mine: true));
      expect(api.calls, containsAll(['timeline-mine', 'vocal-tracks-mine']));
    });

    test('without track links it falls back to the song file', () async {
      api.vocalTracksError = const AnalysisApiException(
        statusCode: 404,
        code: 'vocal_tracks_not_found',
        message: 'none',
      );
      final session = await onIos().download(withTracks());
      expect(api.calls, contains('audio'));
      expect(session.audioFile.path, endsWith('cloud-$_id.mp3'));
      expect(session.hasVocalTracks, isFalse);
    });

    test('a failed track download saves nothing', () async {
      downloader
        ..error = const SocketException('offline')
        ..failOn = 'instrumental';
      await expectLater(
        onIos().download(withTracks()),
        throwsA(isA<SocketException>()),
      );
      expect(Directory('${documents.path}/imported_audio').listSync(), isEmpty);
      expect(await library.load(), isEmpty);
    });

    test(
      'where the tracks cannot play (Android) the song file is used',
      () async {
        final session = await service.download(withTracks());
        expect(service.tracksPlayable, isFalse);
        expect(api.calls, contains('audio'));
        expect(api.calls, isNot(contains('vocal-tracks')));
        expect(session.hasVocalTracks, isFalse);
      },
    );

    test('a tracks-only song whose vocals vanish is not offered', () async {
      final session = await onIos().download(withTracks());
      session.vocalsFile!.deleteSync();
      expect(await library.load(), isEmpty);
    });
  });
}

CloudSong _song({String id = _id}) => CloudSong(
  jobId: id,
  title: 'Sudu Gawuma - La Signore',
  createdAt: DateTime.utc(2026, 10, 23, 7, 45),
  durationSeconds: 215.5,
);

SharedTimeline _timeline() => const SharedTimeline(
  schemaVersion: 1,
  bpm: 88,
  beatsPerBar: 4,
  beatSource: 'test',
  lyricSource: 'test',
  bars: [],
  lyrics: [],
);
