import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
  }) : downloader = downloader ?? DioAudioDownloader();

  final CloudLibraryApi api;
  final AnalyzedSessionLibrary library;
  final AudioDownloader downloader;
  final Future<Directory> Function() documentsDirectory;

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
    final fetched = await Future.wait<Object>([
      api.getSongTimeline(song.jobId, mine: song.mine),
      api.getSongAudioLink(song.jobId, mine: song.mine),
    ]);
    final timeline = fetched[0] as SharedTimeline;
    final link = fetched[1] as CloudAudioLink;

    final documents = await documentsDirectory();
    final directory = Directory(p.join(documents.path, 'imported_audio'));
    await directory.create(recursive: true);
    final type = _audioTypes.contains(link.fileType) ? link.fileType : 'mp3';
    final file = File(p.join(directory.path, 'cloud-${song.jobId}.$type'));
    final partial = File('${file.path}.part');
    try {
      await downloader.download(link.url, partial.path, onProgress: onProgress);
      await partial.rename(file.path);
    } on Object {
      if (await partial.exists()) await partial.delete();
      rethrow;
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
    );
    await library.save(session);
    return session;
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

    final documents = await documentsDirectory();
    final directory = Directory(p.join(documents.path, 'imported_audio'));
    await directory.create(recursive: true);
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
      // Only now, with both complete, do they become real files: a song never
      // ends up with one track and not the other.
      await parts[0].rename(vocals.path);
      await parts[1].rename(instrumental.path);
    } on Object {
      for (final part in parts) {
        if (await part.exists()) await part.delete();
      }
      rethrow;
    }

    final updated = session.withVocalTracks(
      vocals: vocals,
      instrumental: instrumental,
    );
    await library.save(updated);
    return updated;
  }
}
