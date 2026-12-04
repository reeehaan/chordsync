import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vocal_mix/vocal_mix.dart';

import '../data/analysis_client_errors.dart';
import '../data/analysis_job.dart';
import '../data/analyzed_session_library.dart';
import '../../practice_timeline/data/shared_timeline.dart';
import '../data/cloud_library_api.dart';
import 'analyzed_practice_session.dart';

/// Saves a song's audio from a download link to a file.
abstract interface class AudioDownloader {
  Future<void> download(
    String url,
    String destination, {
    void Function(double progress)? onProgress,
  });
}

/// A plain client: the link carries its own permission, and the app's bearer
/// token must never be sent to storage.
class DioAudioDownloader implements AudioDownloader {
  DioAudioDownloader([Dio? dio]) : _dio = dio ?? Dio();

  final Dio _dio;

  @override
  Future<void> download(
    String url,
    String destination, {
    void Function(double progress)? onProgress,
  }) async {
    // Uploads stop at 25 MB, so nothing bigger than this is a real song.
    final cancel = CancelToken();
    await _dio.download(
      url,
      destination,
      cancelToken: cancel,
      onReceiveProgress: (received, total) {
        if (received > maxBytes || total > maxBytes) {
          cancel.cancel('The download is larger than a song can be.');
          return;
        }
        if (total > 0) onProgress?.call(received / total);
      },
    );
  }

  static const maxBytes = 30 * 1024 * 1024;
}

/// Brings a song from the shared library onto this phone: its timeline and its
/// audio, saved like a song analysed here.
class CloudLibraryService {
  CloudLibraryService({
    required this.api,
    required this.library,
    AudioDownloader? downloader,
    this.documentsDirectory = getApplicationDocumentsDirectory,
    bool? tracksPlayable,
  }) : downloader = downloader ?? DioAudioDownloader(),
       tracksPlayable = tracksPlayable ?? VocalMixPlayer.isSupported;

  final CloudLibraryApi api;
  final AnalyzedSessionLibrary library;
  final AudioDownloader downloader;
  final Future<Directory> Function() documentsDirectory;

  /// Whether this phone can play a song from its two vocal tracks (iOS). When
  /// it can, a song that has them is saved as the two tracks instead of its
  /// single file; elsewhere the single file is downloaded as before.
  final bool tracksPlayable;

  static final _safeId = RegExp(r'^[A-Za-z0-9-]{8,64}$');
  static const _audioTypes = {'mp3', 'm4a', 'wav'};

  Future<List<CloudSong>> songs() => api.listSongs();

  Future<List<CloudSong>> mySongs() => api.listMySongs();

  /// The ids of the songs saved on this phone.
  Future<Set<String>> savedIds() async => {
    for (final session in await library.load()) session.job.jobId,
  };

  Future<AnalyzedPracticeSession> download(
    CloudSong song, {
    void Function(double progress)? onProgress,
  }) async {
    // The id becomes part of a file name, so a server that sent something
    // odd cannot make the app write outside its own folder.
    if (!_safeId.hasMatch(song.jobId)) {
      throw const FormatException('Unexpected song id.');
    }
    // The timeline is small and the audio is big: fetch it first, so a failure
    // does not leave a large file behind.
    // The two calls do not depend on each other, so they go out together.
    final asTracks = song.hasVocalTracks && tracksPlayable;
    final fetched = await Future.wait<Object?>([
      api.getSongTimeline(song.jobId, mine: song.mine),
      if (asTracks)
        // Without links the song is fetched as its single file instead.
        api
            .getVocalTrackLinks(song.jobId, mine: song.mine)
            .then<VocalTrackLinks?>((links) => links, onError: (_) => null)
      else
        Future<VocalTrackLinks?>.value(),
    ]);
    final timeline = fetched[0] as SharedTimeline;
    final trackLinks = fetched[1] as VocalTrackLinks?;

    final directory = await _audioDirectory();
    final File file;
    File? vocals;
    File? instrumental;
    if (trackLinks != null) {
      // The song is its two tracks: together they are the whole song.
      (vocals, instrumental) = await _downloadTracks(
        song.jobId,
        trackLinks,
        directory,
        onProgress,
      );
      file = instrumental;
    } else {
      final link = await api.getSongAudioLink(song.jobId, mine: song.mine);
      final type = _audioTypes.contains(link.fileType) ? link.fileType : 'mp3';
      file = File(p.join(directory.path, 'cloud-${song.jobId}.$type'));
      final partial = File('${file.path}.part');
      try {
        await downloader.download(
          link.url,
          partial.path,
          onProgress: onProgress,
        );
        await partial.rename(file.path);
      } on Object {
        if (await partial.exists()) await partial.delete();
        rethrow;
      }
    }

    final now = DateTime.now().toUtc();
    final session = AnalyzedPracticeSession(
      title: song.title,
      audioFile: file,
      job: AnalysisJob(
        jobId: song.jobId,
        status: AnalysisJobStatus.completed,
        createdAt: song.createdAt,
        updatedAt: now,
        error: null,
        resultAvailable: true,
      ),
      timeline: timeline,
      cleanChords: true,
      vocalsFile: vocals,
      instrumentalFile: instrumental,
    );
    await library.save(session);
    return session;
  }

  Future<Directory> _audioDirectory() async {
    final documents = await documentsDirectory();
    final directory = Directory(p.join(documents.path, 'imported_audio'));
    await directory.create(recursive: true);
    return directory;
  }

  /// Downloads both tracks, or neither: they only become real files once
  /// both are complete. [onProgress] runs from 0 to 1 over the pair.
  Future<(File, File)> _downloadTracks(
    String jobId,
    VocalTrackLinks links,
    Directory directory,
    void Function(double progress)? onProgress,
  ) async {
    File target(String name, CloudAudioLink link) {
      final type = _audioTypes.contains(link.fileType) ? link.fileType : 'mp3';
      return File(p.join(directory.path, 'cloud-$jobId-$name.$type'));
    }

    final vocals = target('vocals', links.vocals);
    final instrumental = target('instrumental', links.instrumental);
    final parts = [
      File('${vocals.path}.part'),
      File('${instrumental.path}.part'),
    ];
    try {
      // One after the other, each half of the progress bar.
      await downloader.download(
        links.vocals.url,
        parts[0].path,
        onProgress: (value) => onProgress?.call(value / 2),
      );
      await downloader.download(
        links.instrumental.url,
        parts[1].path,
        onProgress: (value) => onProgress?.call(0.5 + value / 2),
      );
      await parts[0].rename(vocals.path);
      await parts[1].rename(instrumental.path);
    } on Object {
      for (final part in parts) {
        if (await part.exists()) await part.delete();
      }
      rethrow;
    }
    return (vocals, instrumental);
  }

  /// After a song is analysed here: brings its vocal tracks down too, so the
  /// finished song already has them. Never fails: with no tracks (the worker
  /// may not have made them) or no network, the song comes back as it was and
  /// the mic fetches them when first tapped.
  Future<AnalyzedPracticeSession> addVocalTracksAfterAnalysis(
    AnalyzedPracticeSession session, {
    void Function(double progress)? onProgress,
  }) async {
    try {
      final mine = await findVocalTracks(session.job.jobId);
      if (mine == null) return session;
      return await downloadVocalTracks(
        session,
        mine: mine,
        onProgress: onProgress,
      );
    } on Object {
      return session;
    }
  }

  /// Whether the cloud has vocal tracks for [jobId], and if so whether the song
  /// is the person's own (reached through their own routes) or a library song.
  /// Null when it has none. Throws when the cloud can't be reached.
  Future<bool?> findVocalTracks(String jobId) async {
    if (!_safeId.hasMatch(jobId)) return null;
    for (final mine in const [true, false]) {
      try {
        await api.getVocalTrackLinks(jobId, mine: mine);
        return mine;
      } on AnalysisApiException catch (error) {
        // Not this route's song: try the other one. Anything else (no tracks,
        // no sign-in) means there is nothing to offer.
        if (error.code != 'song_not_found') return null;
      }
    }
    return null;
  }

  /// Brings [session]'s two vocal tracks onto this phone, saves the song with
  /// them, and returns it. [onProgress] runs from 0 to 1 over both files.
  /// Throws an [AnalysisApiException] with code `vocal_tracks_not_found` when
  /// the song has none in the cloud.
  Future<AnalyzedPracticeSession> downloadVocalTracks(
    AnalyzedPracticeSession session, {
    bool mine = false,
    void Function(double progress)? onProgress,
  }) async {
    final jobId = session.job.jobId;
    if (!_safeId.hasMatch(jobId)) {
      throw const FormatException('Unexpected song id.');
    }
    final links = await api.getVocalTrackLinks(jobId, mine: mine);
    final (vocals, instrumental) = await _downloadTracks(
      jobId,
      links,
      await _audioDirectory(),
      onProgress,
    );

    final updated = session.withVocalTracks(
      vocals: vocals,
      instrumental: instrumental,
    );
    await library.save(updated);
    return updated;
  }
}
