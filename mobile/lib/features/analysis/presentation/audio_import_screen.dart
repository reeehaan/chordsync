import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../practice_timeline/application/practice_session_factory.dart';
import '../../practice_timeline/data/song_identity.dart';
import '../../practice_timeline/presentation/practice_screen.dart';
import '../../auth/application/profile_controller.dart';
import '../application/analyzed_practice_session.dart';
import '../application/cloud_library_controller.dart';
import '../data/analyzed_session_library.dart';
import 'analysis_journey_v2.dart';
import 'app_shell.dart';
import 'audio_file_selector.dart';
import 'audio_import_controller.dart';
import 'library_home_v2.dart';
import 'song_source_grid.dart';
import '../../tuner/presentation/tuner_tab.dart';

class AudioImportScreen extends StatefulWidget {
  const AudioImportScreen({
    super.key,
    required this.controller,
    required this.fileSelector,
    this.practiceSessionFactory,
    this.sessionLibrary,
    this.cloudLibrary,
    this.accountButton,
    this.profile,
    this.bannerInset,
  });

  /// The shared library in the cloud, or null when the app has none.
  final CloudLibraryController? cloudLibrary;

  /// The account button for the Library header, when the app has accounts.
  final Widget? accountButton;

  /// The signed-in person's profile; their favourite genres order the shelves.
  final ProfileController? profile;

  /// How far the progress banner hangs below the safe area, so the pages can
  /// make room for it.
  final ValueListenable<double>? bannerInset;

  final AudioImportController controller;
  final AudioFileSelector fileSelector;
  final PracticeSessionFactory? practiceSessionFactory;
  final AnalyzedSessionLibrary? sessionLibrary;

  @override
  State<AudioImportScreen> createState() => _AudioImportScreenState();
}

class _AudioImportScreenState extends State<AudioImportScreen> {
  List<AnalyzedPracticeSession> _savedSessions = const [];
  String? _loadedReadyJobId;
  // The song the person last played and how far they got, for the Home card.
  AnalyzedPracticeSession? _lastPractised;
  Duration? _lastPosition;
  // The app opens on the song library (tab 0); upload is the middle tab.
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    // A song brought down from the cloud joins the saved songs.
    widget.cloudLibrary?.onDownloaded = (_) => _loadSavedSessions();
    _loadSavedSessions();
  }

  @override
  void didUpdateWidget(covariant AudioImportScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_refresh);
    widget.controller.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _selectTab(int index) {
    // Only one song is analyzed at a time, so the Add song tab shows how the
    // current one is going.
    if (index == 1 &&
        (widget.controller.isActive ||
            widget.controller.phase == AudioImportPhase.ready)) {
      widget.controller.bringToFront();
    }
    setState(() => _selectedTab = index);
  }

  void _refresh() {
    if (!mounted) return;
    final session = widget.controller.session;
    if (widget.controller.phase == AudioImportPhase.ready &&
        session != null &&
        session.job.jobId != _loadedReadyJobId) {
      _loadedReadyJobId = session.job.jobId;
      _loadSavedSessions();
    }
    setState(() {});
  }

  Future<void> _loadSavedSessions() async {
    final library = widget.sessionLibrary;
    if (library == null) return;
    final sessions = await library.load();
    if (mounted) setState(() => _savedSessions = sessions);
  }

  Future<void> _chooseAudio() async {
    SelectedAudioFile? selection;
    try {
      selection = await widget.fileSelector.chooseAudio();
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not import that audio file. Please try again.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted || selection == null) return;
    final selected = widget.controller.selectFile(
      selection.file,
      displayName: selection.displayName,
    );
    // A valid file goes straight into analysis — there is no separate
    // review step to confirm first.
    if (selected) unawaited(widget.controller.analyze());
  }

  void _showSourceNotice(String title, String message) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 10),
            Text(message),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Got it'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startPractice() async {
    final session = widget.controller.session;
    if (session == null) return;
    // The ready screen stays up until the practice screen has slid over it;
    // clearing it first would show the page underneath for a moment.
    await _openPractice(
      session,
      onOpened: () {
        // The song is open, so it no longer waits on the banner.
        if (mounted && widget.controller.session == session) {
          widget.controller.reset();
        }
      },
    );
  }

  /// Runs [done] once [route] has finished sliding in.
  void _afterSlideIn(PageRoute<void> route, VoidCallback done) {
    final animation = route.animation;
    if (animation == null || animation.isCompleted) {
      done();
      return;
    }
    void listener(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      animation.removeStatusListener(listener);
      done();
    }

    animation.addStatusListener(listener);
  }

  /// Opens a song and remembers it, and how far the person got, so Home can
  /// offer to continue it.
  Future<void> _openPractice(
    AnalyzedPracticeSession session, {
    VoidCallback? onOpened,
  }) async {
    var position = Duration.zero;
    final route = MaterialPageRoute<void>(
      builder: (_) => PracticeScreen(
        analyzedSession: session,
        sessionFactory: widget.practiceSessionFactory,
        onProgress: (p) => position = p,
        onSessionChanged: _saveSession,
        vocalTracks: widget.cloudLibrary,
      ),
    );
    final closed = Navigator.of(context).push<void>(route);
    if (onOpened != null) _afterSlideIn(route, onOpened);
    await closed;
    if (!mounted) return;
    setState(() {
      _lastPractised = session;
      _lastPosition = position;
    });
  }

  /// Keeps what changed about a song during practice: its downloaded vocal
  /// tracks, or how loud its vocals were left.
  Future<void> _saveSession(AnalyzedPracticeSession session) async {
    final library = widget.sessionLibrary;
    if (library == null) return;
    await library.save(session);
    await _loadSavedSessions();
  }

  Future<void> _setCleanChords(
    AnalyzedPracticeSession session,
    bool value,
  ) async {
    final library = widget.sessionLibrary;
    if (library == null) return;
    await library.save(session.withCleanChords(value));
    await _loadSavedSessions();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final showJourney =
        (controller.isActive || controller.phase == AudioImportPhase.ready) &&
        !controller.inBackground;
    // The shell stays built underneath the progress screen, so the library's
    // search and scroll position are still there when the person comes back.
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: showJourney,
          child: TickerMode(
            enabled: !showJourney,
            child: AppShell(
              selectedIndex: _selectedTab,
              onSelected: _selectTab,
              bannerInset: widget.bannerInset,
              pages: [
                LibraryHomeV2(
                  sessions: _savedSessions,
                  onOpen: _openPractice,
                  lastPractised: _lastPractised,
                  lastPosition: _lastPosition,
                  onAddSong: () => _selectTab(1),
                  onCleanChordsChanged: _setCleanChords,
                  cloud: widget.cloudLibrary,
                  accountButton: widget.accountButton,
                  profile: widget.profile,
                ),
                _uploadPage(),
                TunerTab(
                  active: _selectedTab == 2 && !showJourney,
                  onPractise: () => _selectTab(0),
                ),
              ],
            ),
          ),
        ),
        if (showJourney)
          Scaffold(
            body: SafeArea(
              child: controller.phase == AudioImportPhase.ready
                  ? _readyView(controller)
                  : AnalysisJourneyV2(
                      controller: controller,
                      onCancel: controller.cancel,
                      onBack: () {
                        setState(() => _selectedTab = 0);
                        controller.sendToBackground();
                      },
                    ),
            ),
          ),
      ],
    );
  }

  /// The song is done: start practising it, or go back to the upload page to
  /// choose another file. The song is already saved in the library.
  Widget _readyView(AudioImportController controller) {
    final identity = SongIdentity.fromFileName(
      controller.filename ?? controller.session?.title ?? 'Your song',
    );
    return AnalysisReadyView(
      title: identity.title,
      artist: identity.artist,
      onStart: _startPractice,
      onChooseAnother: controller.reset,
      onBack: () {
        setState(() => _selectedTab = 0);
        controller.reset();
      },
    );
  }

  Widget _uploadPage() {
    final controller = widget.controller;
    final isFocusedState =
        controller.isActive || controller.phase == AudioImportPhase.ready;
    final compactViewport = MediaQuery.sizeOf(context).height <= 700;
    // A Builder hands the content a context below the shell's Theme, so
    // Theme.of(context) resolves the upload palette.
    return Builder(
      builder: (context) {
        return SingleChildScrollView(
          // Room to scroll clear of the floating dock.
          padding: EdgeInsets.fromLTRB(
            20,
            compactViewport ? 20 : 28,
            20,
            (compactViewport ? 24 : 40) + MediaQuery.paddingOf(context).bottom,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Upload',
                    style: isFocusedState
                        ? Theme.of(context).textTheme.headlineSmall
                        : Theme.of(context).textTheme.displayMedium,
                  ),
                  if (!isFocusedState) ...[
                    SizedBox(height: compactViewport ? 8 : 12),
                    const Text('Get the chords for any audio track'),
                    SizedBox(height: compactViewport ? 16 : 24),
                    SongSourceGrid(
                      compact: compactViewport,
                      onFiles: _chooseAudio,
                      onYouTube: () => _showSourceNotice(
                        'YouTube',
                        'YouTube can help identify or open a song, but '
                            'ChordSync does not download arbitrary YouTube '
                            'audio. Choose an audio file you own for analysis.',
                      ),
                      onCameraRoll: () => _showSourceNotice(
                        'Camera Roll',
                        'Video import is not connected yet. For now, save or '
                            'export its audio to Files and choose it there.',
                      ),
                      onRecord: () => _showSourceNotice(
                        'Record audio',
                        'Microphone recording is not connected yet. You can '
                            'record with Voice Memos, save it to Files, and '
                            'analyze the exported audio.',
                      ),
                      onShazam: () => _showSourceNotice(
                        'Shazam',
                        'Shazam can help identify a song, but ChordSync does '
                            'not connect to it directly yet. Identify the '
                            'song there, then choose a matching audio file '
                            'you own for analysis.',
                      ),
                    ),
                  ],
                  if (controller.selectedFile != null) ...[
                    SizedBox(height: compactViewport ? 12 : 16),
                    _SelectedAudioCard(controller: controller),
                  ],
                  SizedBox(height: compactViewport ? 8 : 12),
                  _AnalysisStatus(controller: controller),
                  SizedBox(height: compactViewport ? 12 : 16),
                  if (controller.phase == AudioImportPhase.ready)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('startPracticeButton'),
                          onPressed: _startPractice,
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Start Practice'),
                        ),
                        TextButton(
                          onPressed: _chooseAudio,
                          child: const Text('Choose another file'),
                        ),
                      ],
                    )
                  else if ((controller.phase == AudioImportPhase.failed ||
                          controller.phase == AudioImportPhase.cancelled) &&
                      controller.selectedFile != null)
                    // A failed or cancelled analysis is the only case
                    // left needing a manual trigger — picking a file
                    // always starts analysis by itself now.
                    FilledButton(
                      key: const ValueKey('retryAnalysisButton'),
                      onPressed: controller.canAnalyze
                          ? controller.analyze
                          : null,
                      child: const Text('Retry Analysis'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SelectedAudioCard extends StatelessWidget {
  const _SelectedAudioCard({required this.controller});

  final AudioImportController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.music_note_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    controller.filename!,
                    key: const ValueKey('selectedFilename'),
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const Divider(height: 22),
            Text(
              '${controller.extension!.toUpperCase()} • '
              '${_formatBytes(controller.fileSizeBytes)}',
            ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int? bytes) {
    if (bytes == null) return 'Size unavailable';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _AnalysisStatus extends StatelessWidget {
  const _AnalysisStatus({required this.controller});

  final AudioImportController controller;

  @override
  Widget build(BuildContext context) {
    final label = switch (controller.phase) {
      AudioImportPhase.idle || AudioImportPhase.fileSelected => null,
      AudioImportPhase.uploading => 'Uploading your song…',
      AudioImportPhase.finishingUpload => 'Finishing upload…',
      AudioImportPhase.queued => 'Waiting to analyze…',
      AudioImportPhase.processing => 'Analyzing your song…',
      AudioImportPhase.preparing => 'Preparing your practice sheet…',
      AudioImportPhase.ready => 'Ready to practice',
      AudioImportPhase.failed => controller.errorMessage,
      AudioImportPhase.cancelled => 'Stopped waiting. You can try again.',
    };
    if (label == null) return const SizedBox.shrink();

    final progress = controller.uploadProgress;
    final isReady = controller.phase == AudioImportPhase.ready;
    final isFailure = controller.phase == AudioImportPhase.failed;
    return Semantics(
      liveRegion: true,
      label: label,
      value: progress == null ? null : '${(progress * 100).round()} percent',
      child: Column(
        children: [
          if (isReady || isFailure) ...[
            Icon(
              isReady ? Icons.check_circle_outline : Icons.error_outline,
              color: isReady ? ChordSyncColors.success : ChordSyncColors.error,
              size: 32,
            ),
            const SizedBox(height: 8),
          ],
          if (controller.isActive) ...[
            LinearProgressIndicator(
              value: controller.phase == AudioImportPhase.uploading
                  ? progress
                  : null,
            ),
            const SizedBox(height: 10),
          ],
          Text(
            progress != null && controller.phase == AudioImportPhase.uploading
                ? 'Uploading your song… ${(progress * 100).round()}%'
                : label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (isReady)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Your practice sheet is ready.'),
            ),
        ],
      ),
    );
  }
}
