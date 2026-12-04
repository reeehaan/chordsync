import 'dart:async';
import 'dart:io';

import 'package:chordsync/design_system/haptics.dart';
import 'package:chordsync/features/analysis/application/analyzed_practice_session.dart';
import 'package:chordsync/features/analysis/application/vocal_track_source.dart';
import 'package:chordsync/features/analysis/data/analysis_client_errors.dart';
import 'package:chordsync/features/analysis/data/analysis_job.dart';
import 'package:chordsync/features/practice_timeline/application/practice_session_factory.dart';
import 'package:chordsync/features/practice_timeline/presentation/practice_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_practice_audio_player.dart';
import '../../../fixtures/long_shared_timeline.dart';

class FakeVocalTrackSource implements VocalTrackSource {
  FakeVocalTrackSource({this.inCloud = true});

  bool inCloud;

  /// The lists don't know about this song, but asking the cloud finds tracks.
  bool foundByAsking = false;
  final checks = <String>[];
  bool _asked = false;
  Object? error;
  Completer<void>? hold;
  final downloads = <String>[];
  late File vocals;
  late File instrumental;

  @override
  bool hasVocalTracks(String jobId) => inCloud || (_asked && foundByAsking);

  @override
  Future<bool> checkVocalTracks(String jobId) async {
    checks.add(jobId);
    _asked = true;
    return foundByAsking;
  }

  @override
  Future<AnalyzedPracticeSession> downloadVocalTracks(
    AnalyzedPracticeSession session, {
    void Function(double progress)? onProgress,
  }) async {
    downloads.add(session.job.jobId);
    onProgress?.call(0.4);
    await hold?.future;
    if (error != null) throw error!;
    onProgress?.call(1);
    return session.withVocalTracks(vocals: vocals, instrumental: instrumental);
  }
}

void main() {
  setUp(() => Haptics.enabled = false);

  late Directory directory;
  late AnalyzedPracticeSession session;
  final control = find.byKey(const ValueKey('vocalLevelControl'));
  final ring = find.byKey(const ValueKey('vocalTracksProgress'));

  setUp(() {
    directory = Directory.systemTemp.createTempSync('chordsync-vocals-');
    session = AnalyzedPracticeSession(
      title: 'Song',
      job: AnalysisJob(
        jobId: 'vocals-song',
        status: AnalysisJobStatus.completed,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        error: null,
        resultAvailable: true,
      ),
      audioFile: File('${directory.path}/song.mp3')..writeAsBytesSync([1]),
      timeline: longSharedTimeline(),
    );
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> open(
    WidgetTester tester,
    FakePracticeAudioPlayer player, {
    ValueChanged<AnalyzedPracticeSession>? onSessionChanged,
    VocalTrackSource? vocalTracks,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: PracticeScreen(
          analyzedSession: session,
          sessionFactory: PracticeSessionFactory(
            audioPlayerFactory: (_) => player,
          ),
          onSessionChanged: onSessionChanged,
          vocalTracks: vocalTracks,
        ),
      ),
    );
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (find.byType(Slider).evaluate().isNotEmpty) break;
    }
  }

  FakeVocalTrackSource cloud() => FakeVocalTrackSource()
    ..vocals = (File('${directory.path}/v.mp3')..writeAsBytesSync([1]))
    ..instrumental = (File('${directory.path}/i.mp3')..writeAsBytesSync([2]));

  testWidgets('a song without vocal tracks anywhere has no mic', (
    tester,
  ) async {
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: FakeVocalTrackSource(inCloud: false),
    );
    expect(control, findsNothing);
  });

  testWidgets('no mic where the player cannot use tracks (Android)', (
    tester,
  ) async {
    await open(tester, FakePracticeAudioPlayer(), vocalTracks: cloud());
    expect(control, findsNothing);
  });

  testWidgets('a song with vocal tracks shows the mic above the speed button', (
    tester,
  ) async {
    await open(tester, FakePracticeAudioPlayer(supportsVocalLevel: true));
    expect(control, findsOneWidget);
    final mic = tester.getRect(control);
    final speed = tester.getRect(find.byKey(const ValueKey('speedSelector')));
    expect(mic.center.dx, closeTo(speed.center.dx, 1));
    expect(mic.bottom, lessThan(speed.top));
  });

  testWidgets('dragging the bar changes the vocals and is remembered', (
    tester,
  ) async {
    final player = FakePracticeAudioPlayer(supportsVocalLevel: true);
    final saved = <AnalyzedPracticeSession>[];
    await open(tester, player, onSessionChanged: saved.add);

    await tester.tap(control);
    await tester.pumpAndSettle();
    final bar = tester.getRect(control);
    await tester.dragFrom(
      bar.topCenter + const Offset(0, 10),
      const Offset(0, 300),
    );
    await tester.pump();
    expect(player.vocalLevelCalls.last, 0);

    await tester.tapAt(const Offset(30, 300));
    await tester.pumpAndSettle();
    expect(saved.single.vocalLevel, 0);
  });

  testWidgets('the bar folds by itself a few seconds after the last change', (
    tester,
  ) async {
    final player = FakePracticeAudioPlayer(supportsVocalLevel: true);
    final saved = <AnalyzedPracticeSession>[];
    await open(tester, player, onSessionChanged: saved.add);

    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(tester.getSize(control).height, 168);

    // A change restarts the countdown.
    await tester.pump(const Duration(seconds: 2));
    final bar = tester.getRect(control);
    await tester.tapAt(bar.center);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getSize(control).height, 168, reason: 'only 2 s since touch');

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.getSize(control).height, 44);
    expect(saved.single.vocalLevel, isNot(1), reason: 'the level is kept');
  });

  testWidgets('the bar does not fold while a finger is dragging it', (
    tester,
  ) async {
    await open(tester, FakePracticeAudioPlayer(supportsVocalLevel: true));
    await tester.tap(control);
    await tester.pumpAndSettle();

    final bar = tester.getRect(control);
    final finger = await tester.startGesture(bar.center);
    await finger.moveBy(const Offset(0, 20));
    await tester.pump(const Duration(seconds: 5));
    expect(tester.getSize(control).height, 168);

    await finger.up();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.getSize(control).height, 44);
  });

  testWidgets('the mic is the karaoke drawing, slashed when muted', (
    tester,
  ) async {
    await open(tester, FakePracticeAudioPlayer(supportsVocalLevel: true));
    expect(find.byKey(const ValueKey('vocalMicIcon')), findsOneWidget);
    expect(find.byKey(const ValueKey('vocalMicSlash')), findsNothing);

    await tester.tap(control);
    await tester.pumpAndSettle();
    final bar = tester.getRect(control);
    await tester.dragFrom(
      bar.topCenter + const Offset(0, 10),
      const Offset(0, 300),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('vocalMicSlash')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });

  testWidgets('first tap downloads the tracks, with a ring, then opens', (
    tester,
  ) async {
    final player = FakePracticeAudioPlayer(acceptsVocalTracks: true);
    final source = cloud()..hold = Completer<void>();
    final saved = <AnalyzedPracticeSession>[];
    await open(
      tester,
      player,
      vocalTracks: source,
      onSessionChanged: saved.add,
    );
    expect(control, findsOneWidget);
    expect(ring, findsNothing);

    await tester.tap(control);
    await tester.pump();
    expect(source.downloads, ['vocals-song']);
    expect(ring, findsOneWidget);
    expect(
      tester.widget<CircularProgressIndicator>(ring).value,
      closeTo(0.4, 0.001),
    );
    // A second tap while downloading does nothing.
    await tester.tap(control);
    await tester.pump();
    expect(source.downloads, hasLength(1));

    source.hold!.complete();
    await tester.pumpAndSettle();
    expect(ring, findsNothing);
    expect(player.addedVocalTracks.single.$1.path, source.vocals.path);
    expect(saved.single.hasVocalTracks, isTrue);
    // The bar opened by itself.
    expect(tester.getSize(control).height, 168);
  });

  testWidgets('a song with no tracks in the cloud says so and hides the mic', (
    tester,
  ) async {
    final source = cloud()
      ..error = const AnalysisApiException(
        statusCode: 404,
        code: 'vocal_tracks_not_found',
        message: 'none',
      );
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: source,
    );
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(
      find.text("Vocal control isn't available for this song yet."),
      findsOneWidget,
    );
    expect(control, findsNothing);
  });

  testWidgets('a failed download can be tried again', (tester) async {
    final source = cloud()..error = const SocketException('offline');
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: source,
    );
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(
      find.text("Couldn't download the vocal tracks. Try again."),
      findsOneWidget,
    );
    expect(ring, findsNothing);
    expect(tester.getSize(control).height, 44, reason: 'still the button');

    source.error = null;
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(source.downloads, hasLength(2));
    expect(tester.getSize(control).height, 168);
  });

  testWidgets('a song the lists missed still gets the mic once asked', (
    tester,
  ) async {
    final source = cloud()
      ..inCloud = false
      ..foundByAsking = true;
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: source,
    );
    await tester.pumpAndSettle();
    expect(source.checks, ['vocals-song']);
    expect(control, findsOneWidget);
  });

  testWidgets('no mic when asking finds no tracks', (tester) async {
    final source = cloud()..inCloud = false;
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: source,
    );
    await tester.pumpAndSettle();
    expect(source.checks, ['vocals-song']);
    expect(control, findsNothing);
  });

  testWidgets('a song already known to have tracks is not asked about', (
    tester,
  ) async {
    final source = cloud();
    await open(
      tester,
      FakePracticeAudioPlayer(acceptsVocalTracks: true),
      vocalTracks: source,
    );
    await tester.pumpAndSettle();
    expect(source.checks, isEmpty);
  });
}
