import 'dart:io';

import '../../practice_timeline/application/practice_timeline_validator.dart';
import '../data/analysis_api_client.dart';
import '../data/analysis_client_errors.dart';
import 'analysis_job_poller.dart';
import 'analyzed_practice_session.dart';
import 'practice_preparation_error.dart';

export 'analyzed_practice_session.dart';
export 'practice_preparation_error.dart';

abstract interface class AnalysisPracticePreparation {
  Future<AnalyzedPracticeSession> prepare({
    required String title,
    required File audioFile,
    AnalysisUploadProgress? onUploadProgress,
    AnalysisPollingCancellationToken? cancellation,
    AnalysisJobUpdate? onJobUpdated,
  });
}

/// Brings a freshly analysed song's vocal tracks onto the phone, returning the
/// song with them (or unchanged when there are none). Must not throw.
typedef VocalTracksAfterAnalysis =
    Future<AnalyzedPracticeSession> Function(AnalyzedPracticeSession session);

class AnalysisPracticeCoordinator implements AnalysisPracticePreparation {
  factory AnalysisPracticeCoordinator({
    required AnalysisApiClient client,
    required AnalysisJobPolling polling,
    VocalTracksAfterAnalysis? vocalTracks,
    Duration vocalTracksTimeout = const Duration(seconds: 90),
  }) => AnalysisPracticeCoordinator._(
    client,
    polling,
    vocalTracks,
    vocalTracksTimeout,
  );

  const AnalysisPracticeCoordinator._(
    this._client,
    this._polling,
    this._vocalTracks,
    this._vocalTracksTimeout,
  );

  final AnalysisApiClient _client;
  final AnalysisJobPolling _polling;
  final VocalTracksAfterAnalysis? _vocalTracks;

  /// The longest a finished song waits for its vocal tracks to come down.
  final Duration _vocalTracksTimeout;

  @override
  Future<AnalyzedPracticeSession> prepare({
    required String title,
    required File audioFile,
    AnalysisUploadProgress? onUploadProgress,
    AnalysisPollingCancellationToken? cancellation,
    AnalysisJobUpdate? onJobUpdated,
  }) async {
    await _ensureReadable(audioFile);
    final createdJob = await _client.createJob(
      title: title,
      audioFile: audioFile,
      onSendProgress: onUploadProgress,
      cancellation: cancellation,
    );
    onJobUpdated?.call(createdJob);
    final AnalysisCompletedResult completed;
    try {
      completed = await _polling.pollUntilComplete(
        createdJob.jobId,
        cancellation: cancellation,
        onJobUpdated: onJobUpdated,
      );
    } on AnalysisPollingCancelledException {
      await _cancelQuietly(createdJob.jobId);
      rethrow;
    }
    await _ensureReadable(audioFile);
    try {
      PracticeTimelineValidator.validate(completed.timeline);
    } on FormatException catch (_) {
      throw const PracticePreparationException(
        PracticePreparationErrorCode.timelineIncompatible,
        'The analyzed timeline cannot be used for practice.',
      );
    }
    final session = AnalyzedPracticeSession(
      title: title,
      job: completed.job,
      audioFile: audioFile,
      timeline: completed.timeline,
      cleanChords: true,
    );
    final vocalTracks = _vocalTracks;
    if (vocalTracks == null) return session;
    // The finished song comes with its vocal tracks, so the mic works at once.
    // A slow or failed download never holds the song back for long.
    try {
      return await vocalTracks(session).timeout(_vocalTracksTimeout);
    } on Object {
      return session;
    }
  }

  /// Tells the server to stop, without letting a slow or failing request
  /// delay or replace the cancellation the caller is about to see.
  Future<void> _cancelQuietly(String jobId) async {
    try {
      await _client.cancelJob(jobId).timeout(const Duration(seconds: 5));
    } on Object {
      // Best effort.
    }
  }

  Future<void> _ensureReadable(File audioFile) async {
    try {
      final handle = await audioFile.open(mode: FileMode.read);
      await handle.close();
    } on FileSystemException catch (_) {
      throw const PracticePreparationException(
        PracticePreparationErrorCode.localAudioUnavailable,
        'The selected local audio file is no longer available.',
      );
    }
  }
}
