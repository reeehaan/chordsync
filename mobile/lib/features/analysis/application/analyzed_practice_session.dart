import 'dart:io';

import '../../practice_timeline/data/shared_timeline.dart';
import '../data/analysis_job.dart';

class AnalyzedPracticeSession {
  AnalyzedPracticeSession({
    required this.title,
    required this.job,
    required this.audioFile,
    required this.timeline,
    this.cleanChords = false,
    this.vocalsFile,
    this.instrumentalFile,
    this.vocalLevel = 1,
  });

  final String title;
  final AnalysisJob job;
  final File audioFile;

  /// The song as the analysis made it: this is what is saved.
  final SharedTimeline timeline;

  /// Whether practice shows the chords with the too-brief ones taken out.
  final bool cleanChords;

  /// The song's singing on its own, once downloaded. With [instrumentalFile]
  /// it lets the vocals be turned up and down.
  final File? vocalsFile;

  /// The song with the singing taken out, once downloaded.
  final File? instrumentalFile;

  /// How loud the vocals were left: 0 muted, 1 as recorded.
  final double vocalLevel;

  /// Whether both vocal tracks are on this phone.
  bool get hasVocalTracks => vocalsFile != null && instrumentalFile != null;

  /// The song was saved from the library as its two tracks only: there is no
  /// separate song file, and [audioFile] is the instrumental track. It plays
  /// from both tracks together.
  bool get playsFromTracksOnly =>
      hasVocalTracks && audioFile.path == instrumentalFile!.path;

  /// This song with the clean-up switched on or off.
  AnalyzedPracticeSession withCleanChords(bool value) =>
      _copy(cleanChords: value);

  /// This song with its vocal tracks downloaded.
  AnalyzedPracticeSession withVocalTracks({
    required File vocals,
    required File instrumental,
  }) => _copy(vocalsFile: vocals, instrumentalFile: instrumental);

  /// This song with the vocals left at [level].
  AnalyzedPracticeSession withVocalLevel(double level) =>
      _copy(vocalLevel: level.clamp(0, 1).toDouble());

  AnalyzedPracticeSession _copy({
    bool? cleanChords,
    File? vocalsFile,
    File? instrumentalFile,
    double? vocalLevel,
  }) => AnalyzedPracticeSession(
    title: title,
    job: job,
    audioFile: audioFile,
    timeline: timeline,
    cleanChords: cleanChords ?? this.cleanChords,
    vocalsFile: vocalsFile ?? this.vocalsFile,
    instrumentalFile: instrumentalFile ?? this.instrumentalFile,
    vocalLevel: vocalLevel ?? this.vocalLevel,
  );

  /// The song as practice shows it.
  late final SharedTimeline practiceTimeline = cleanChords
      ? timeline.withCleanChords()
      : timeline;
}
