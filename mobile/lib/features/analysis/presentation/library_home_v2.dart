import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../../../design_system/pressable_scale.dart';
import '../../../design_system/staggered_entrance.dart';
import '../../practice_timeline/data/song_identity.dart';
import '../application/analyzed_practice_session.dart';
import '../application/cloud_library_controller.dart';
import '../data/cloud_library_api.dart';
import '../data/embedded_cover_art.dart';
import '../../auth/application/profile_controller.dart';
import 'continue_practising_card.dart';
import 'cover_tile.dart';
import 'discover_section.dart';
import 'home_greeting_header.dart';
import 'song_cover.dart';
import 'upload_theme.dart';

/// The redesigned Home tab: the same library as [LibraryHome], with a
/// greeting and a "Continue practising" card at the top in place of the old
/// title and "Picked for you" banner.
class LibraryHomeV2 extends StatefulWidget {
  const LibraryHomeV2({
    super.key,
    required this.sessions,
    required this.onOpen,
    required this.onAddSong,
    this.onCleanChordsChanged,
    this.cloud,
    this.accountButton,
    this.profile,
    this.lastPractised,
    this.lastPosition,
  });

  /// The song shown in "Continue practising". The newest saved song when null.
  final AnalyzedPracticeSession? lastPractised;

  /// Where the person stopped in [lastPractised], when known.
  final Duration? lastPosition;

  final List<AnalyzedPracticeSession> sessions;
  final ValueChanged<AnalyzedPracticeSession> onOpen;
  final VoidCallback onAddSong;

  /// Called when a song's chord clean-up is switched on or off.
  final void Function(AnalyzedPracticeSession session, bool value)?
  onCleanChordsChanged;

  /// The shared library in the cloud. Null when the app has no cloud to ask
  /// (local development), and the section is then left out.
  final CloudLibraryController? cloud;

  /// Shown beside the title when the app has accounts; null otherwise.
  final Widget? accountButton;

  /// The signed-in person's profile, for ordering the genre shelves by their taste.
  final ProfileController? profile;

  @override
  State<LibraryHomeV2> createState() => _LibraryHomeV2State();
}

class _LibraryHomeV2State extends State<LibraryHomeV2> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  bool _showAllSaved = false;

  /// The genre chip chosen above the person's own songs; null shows them all.
  String? _genreFilter;

  /// The chip for songs whose genre is not known yet.
  static const _noGenre = '\u0000none';

  /// How many of the person's own songs show before "Show all".
  static const _recentCount = 5;

  @override
  void initState() {
    super.initState();
    widget.cloud?.addListener(_refresh);
    widget.profile?.addListener(_refresh);
    final cloud = widget.cloud;
    if (cloud != null && cloud.status == CloudLibraryStatus.idle) {
      cloud.refresh();
    }
  }

  @override
  void didUpdateWidget(LibraryHomeV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cloud != widget.cloud) {
      oldWidget.cloud?.removeListener(_refresh);
      widget.cloud?.addListener(_refresh);
    }
    if (oldWidget.profile != widget.profile) {
      oldWidget.profile?.removeListener(_refresh);
      widget.profile?.addListener(_refresh);
    }
  }

  /// The cloud list or the profile changed: genres and the greeting may too.
  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.cloud?.removeListener(_refresh);
    widget.profile?.removeListener(_refresh);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Songs whose title or artist contains every word typed, in any order.
  List<AnalyzedPracticeSession> get _matches {
    final words = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) {
      final genre = _activeGenre(_genreChips);
      if (genre == null) return widget.sessions;
      return [
        for (final session in widget.sessions)
          if (genre == _noGenre
              ? _genresOf(session).isEmpty
              : _genresOf(session).contains(genre))
            session,
      ];
    }
    return [
      for (final session in widget.sessions)
        if (_containsAll(_haystack(session), words)) session,
    ];
  }

  List<String> get _words => _query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();

  /// The signed-in person's name, empty until the profile is known.
  String get _name => widget.profile?.profile?.name.trim() ?? '';

  /// The song for "Continue practising", or null with no saved songs.
  AnalyzedPracticeSession? get _continueSession =>
      widget.lastPractised ??
      (widget.sessions.isEmpty ? null : widget.sessions.first);

  /// The genres of one of the person's saved songs, taken from the same song in
  /// the cloud library: by its id, or failing that by its title (a copy that was
  /// replaced by a newer analysis has a different id).
  List<String> _genresOf(AnalyzedPracticeSession session) {
    final songs = widget.cloud?.songs ?? const <CloudSong>[];
    for (final song in songs) {
      if (song.jobId == session.job.jobId) return song.genres;
    }
    final key = _titleKey(session.title);
    for (final song in songs) {
      if (_titleKey(song.title) == key) return song.genres;
    }
    return const [];
  }

  static String _titleKey(String name) => SongIdentity.fromFileName(
    name,
  ).title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  /// The genre chips for the person's songs: each genre with how many of their
  /// songs it has, biggest first, and songs with no genre yet last.
  List<(String, int)> get _genreChips {
    final counts = <String, int>{};
    var untagged = 0;
    for (final session in widget.sessions) {
      final genres = _genresOf(session);
      if (genres.isEmpty) untagged++;
      for (final genre in genres.toSet()) {
        counts[genre] = (counts[genre] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return const []; // nothing is tagged: no chips at all
    final sorted = counts.entries.toList()
      ..sort((a, b) {
        final bySize = b.value.compareTo(a.value);
        return bySize != 0 ? bySize : a.key.compareTo(b.key);
      });
    return [
      for (final entry in sorted) (entry.key, entry.value),
      if (untagged > 0) (_noGenre, untagged),
    ];
  }

  /// The chip in effect: the chosen one, unless no song has that genre any more.
  String? _activeGenre(List<(String, int)> chips) =>
      chips.any((chip) => chip.$1 == _genreFilter) ? _genreFilter : null;

  /// The genres the person picked at sign-up, in the order they chose them.
  List<String> get _favourites => widget.profile?.profile?.genres ?? const [];

  /// Changes in the cloud list or in the person's profile redraw the shelves.
  Listenable _tasteAnd(CloudLibraryController cloud) => widget.profile == null
      ? cloud
      : Listenable.merge([cloud, widget.profile!]);

  /// Cloud songs not already on this phone that match the search.
  List<CloudSong> _cloudMatches(CloudLibraryController cloud) {
    final onPhone = {for (final s in widget.sessions) s.job.jobId};
    final words = _words;
    return [
      for (final song in cloud.songs)
        if (!onPhone.contains(song.jobId) &&
            !cloud.isSaved(song.jobId) &&
            _containsAll(_cloudHaystack(song), words))
          song,
    ];
  }

  static String _cloudHaystack(CloudSong song) {
    final identity = SongIdentity.fromFileName(song.title);
    return '${identity.title} ${identity.artist ?? ''} ${song.title} '
            '${song.artist ?? ''} ${song.genres.join(' ')}'
        .toLowerCase();
  }

  void _dismissKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  static bool _containsAll(String text, List<String> words) =>
      words.every(text.contains);

  String _haystack(AnalyzedPracticeSession session) {
    final identity = SongIdentity.fromFileName(session.title);
    return '${identity.title} ${identity.artist ?? ''} ${session.title} '
            '${_genresOf(session).join(' ')}'
        .toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final sessions = widget.sessions;
    final matches = _matches;
    final searching = _query.trim().isNotEmpty;
    // Tapping anywhere that is not a control, or scrolling the list, puts the
    // keyboard away; so does the search key.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismissKeyboard,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          20,
          28,
          20,
          // The glass dock floats over the page; leave room to scroll clear.
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          HomeGreetingHeader(name: _name, accountButton: widget.accountButton),
          const SizedBox(height: 20),
          if (_continueSession case final last?) ...[
            ContinuePractisingCard.fromSession(
              last,
              key: ValueKey('continue-${last.job.jobId}'),
              position: identical(last, widget.lastPractised)
                  ? widget.lastPosition
                  : null,
              onResume: () => widget.onOpen(last),
            ),
            const SizedBox(height: 20),
          ],
          if (sessions.isNotEmpty) ...[
            TextField(
              key: const ValueKey('songSearchField'),
              controller: _search,
              focusNode: _searchFocus,
              onChanged: (value) => setState(() => _query = value),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _dismissKeyboard(),
              decoration: InputDecoration(
                hintText: 'Search songs or artists',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searching
                    ? IconButton(
                        key: const ValueKey('clearSongSearch'),
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 20),
          ] else
            const SizedBox(height: 8),
          if (sessions.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Icon(Icons.library_music_outlined, size: 42),
                    const SizedBox(height: 12),
                    Text(
                      'No analyzed songs yet',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Add an audio file to create your first practice sheet.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: widget.onAddSong,
                      icon: const Icon(Icons.add),
                      label: const Text('Add a song'),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Your songs',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Text(
                  searching || _activeGenre(_genreChips) != null
                      ? '${matches.length} of ${sessions.length}'
                      : '${sessions.length} saved',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: UploadPalette.secondaryText,
                  ),
                ),
              ],
            ),
            if (!searching && _genreChips.isNotEmpty) ...[
              const SizedBox(height: 10),
              _GenreChips(
                chips: _genreChips,
                total: sessions.length,
                selected: _activeGenre(_genreChips),
                noGenre: _noGenre,
                onSelected: (genre) => setState(() {
                  _genreFilter = genre;
                  _showAllSaved = false;
                }),
              ),
            ],
            const SizedBox(height: 12),
            if (matches.isEmpty)
              Padding(
                key: const ValueKey('noSongMatches'),
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No songs match "${_query.trim()}".',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: UploadPalette.secondaryText,
                  ),
                ),
              ),
            for (final (index, session)
                in (searching || _showAllSaved
                        ? matches
                        : matches.take(_recentCount))
                    .indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: StaggeredEntrance(
                  key: ValueKey('entrance-${session.job.jobId}'),
                  identity: session.job.jobId,
                  index: index,
                  child: PressableScale(
                    child: _SavedPracticeCard(
                      key: ValueKey('card-${session.job.jobId}'),
                      session: session,
                      genres: _genresOf(session),
                      onOpen: () => widget.onOpen(session),
                      onCleanChordsChanged: widget.onCleanChordsChanged == null
                          ? null
                          : (value) =>
                                widget.onCleanChordsChanged!(session, value),
                    ),
                  ),
                ),
              ),
            if (!searching && matches.length > _recentCount)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('toggleAllSaved'),
                  onPressed: () =>
                      setState(() => _showAllSaved = !_showAllSaved),
                  child: Text(
                    _showAllSaved
                        ? 'Show fewer'
                        : 'Show all ${matches.length} songs',
                  ),
                ),
              ),
          ],
          if (widget.cloud case final cloud?)
            ListenableBuilder(
              listenable: _tasteAnd(cloud),
              builder: (context, _) => searching
                  ? _CloudSection(
                      cloud: cloud,
                      songs: _cloudMatches(cloud),
                      searching: searching,
                    )
                  : DiscoverSection(
                      cloud: cloud,
                      songs: _cloudMatches(cloud),
                      favourites: _favourites,
                      showHero: false,
                    ),
            ),
        ],
      ),
    );
  }
}

/// Song names are set a little heavier, and their details a little darker,
/// than the default text so cards read clearly on the parchment page.
Color get _cardSecondary =>
    ChordSyncColors.dark ? const Color(0xFFD3C1AD) : const Color(0xFF55473C);

TextStyle? _cardTitle(TextTheme textTheme) => textTheme.titleMedium?.copyWith(
  fontWeight: FontWeight.w700,
  color: ChordSyncColors.textPrimary,
);

class _SavedPracticeCard extends StatefulWidget {
  const _SavedPracticeCard({
    super.key,
    required this.session,
    required this.onOpen,
    this.onCleanChordsChanged,
    this.genres = const [],
  });

  final AnalyzedPracticeSession session;
  final ValueChanged<bool>? onCleanChordsChanged;

  /// What kind of music it is, when known.
  final List<String> genres;
  final VoidCallback onOpen;

  @override
  State<_SavedPracticeCard> createState() => _SavedPracticeCardState();
}

class _SavedPracticeCardState extends State<_SavedPracticeCard> {
  /// Covers already read this run, so scrolling back does not read the file
  /// again.
  static final Map<String, Future<Uint8List?>> _covers = {};

  late final Future<Uint8List?> _cover = _covers.putIfAbsent(
    widget.session.audioFile.path,
    () => EmbeddedCoverArt.read(widget.session.audioFile),
  );

  /// Whether one-beat chords are hidden is a choice per song: some songs
  /// really do change chord that fast.
  Future<void> _showChordSettings(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      builder: (sheet) {
        var value = widget.session.cleanChords;
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            child: SwitchListTile(
              key: const ValueKey('cleanChordsSwitch'),
              title: const Text('Hide one-beat chords'),
              subtitle: const Text(
                'Turn this off if quick chord changes in this song are '
                'missing.',
              ),
              value: value,
              onChanged: (next) {
                setSheetState(() => value = next);
                widget.onCleanChordsChanged!(next);
              },
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final identity = SongIdentity.fromFileName(session.title);
    final textTheme = Theme.of(context).textTheme;
    final chords = _firstChords(session, 4);
    return Card(
      child: InkWell(
        key: ValueKey('savedPractice-${session.job.jobId}'),
        borderRadius: BorderRadius.circular(16),
        onTap: widget.onOpen,
        onLongPress: widget.onCleanChordsChanged == null
            ? null
            : () => _showChordSettings(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Row(
            children: [
              CoverTile(future: _cover, seed: identity.title),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      identity.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _cardTitle(textTheme),
                    ),
                    if (identity.artist != null)
                      Text(
                        identity.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          color: _cardSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (widget.genres.isNotEmpty)
                      Text(
                        widget.genres.join(' · '),
                        key: ValueKey('savedGenres-${session.job.jobId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: ChordSyncColors.brand,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      '${_duration(session.timeline.endTime)} · '
                      '${session.timeline.bpm.toStringAsFixed(0)} BPM',
                      style: textTheme.bodySmall?.copyWith(
                        color: _cardSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (chords.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final chord in chords) _ChordChip(chord),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: ChordSyncColors.surfaceAlt,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 22,
                    color: ChordSyncColors.brand,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The first [limit] different chords in the order they are played.
  static List<String> _firstChords(AnalyzedPracticeSession session, int limit) {
    final seen = <String>[];
    for (final bar in session.practiceTimeline.bars) {
      for (final beat in bar.beats) {
        if (beat.chord != 'N' && !seen.contains(beat.chord)) {
          seen.add(beat.chord);
          if (seen.length == limit) return seen;
        }
      }
    }
    return seen;
  }

  static String _duration(double seconds) {
    final total = seconds.round();
    final secs = (total % 60).toString().padLeft(2, '0');
    return '${total ~/ 60}:$secs';
  }
}

class _ChordChip extends StatelessWidget {
  const _ChordChip(this.chord);

  final String chord;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ChordSyncColors.surfaceAlt,
        border: Border.all(
          color: ChordSyncColors.brand.withValues(alpha: 0.45),
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Text(
          chord,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: ChordSyncColors.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// A sideways row of pills above the person's songs: All, then each genre with
/// how many of their songs it has.
class _GenreChips extends StatelessWidget {
  const _GenreChips({
    required this.chips,
    required this.total,
    required this.selected,
    required this.noGenre,
    required this.onSelected,
  });

  final List<(String, int)> chips;
  final int total;
  final String? selected;
  final String noGenre;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final all = <(String?, String, int)>[
      (null, 'All', total),
      for (final chip in chips)
        (chip.$1, chip.$1 == noGenre ? 'No genre yet' : chip.$1, chip.$2),
    ];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: all.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (value, label, count) = all[index];
          final isSelected = value == selected;
          return Semantics(
            button: true,
            selected: isSelected,
            label: '$label, $count ${count == 1 ? 'song' : 'songs'}',
            child: ExcludeSemantics(
              child: ChoiceChip(
                key: ValueKey('genreChip-${value ?? 'all'}'),
                label: Text('$label · $count'),
                selected: isSelected,
                showCheckmark: false,
                labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: isSelected
                      ? Colors.white
                      : ChordSyncColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                selectedColor: ChordSyncColors.brand,
                backgroundColor: ChordSyncColors.surface,
                side: BorderSide(
                  color: isSelected
                      ? ChordSyncColors.brand
                      : ChordSyncColors.cardEdge,
                ),
                onSelected: (_) {
                  Haptics.selection();
                  onSelected(value);
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The songs in the shared library that are not on this phone yet.
class _CloudSection extends StatelessWidget {
  const _CloudSection({
    required this.cloud,
    required this.songs,
    required this.searching,
  });

  final CloudLibraryController cloud;
  final List<CloudSong> songs;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodyMedium?.copyWith(
      color: UploadPalette.secondaryText,
    );
    final loading = cloud.status == CloudLibraryStatus.loading;
    final failed = cloud.status == CloudLibraryStatus.failed;
    return Padding(
      key: const ValueKey('cloudSection'),
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('From the cloud', style: textTheme.titleLarge),
              ),
              if (loading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  key: const ValueKey('refreshCloudSongs'),
                  tooltip: 'Refresh cloud songs',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh),
                  onPressed: cloud.refresh,
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (failed)
            Padding(
              key: const ValueKey('cloudFailed'),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Could not reach the cloud library. Check your connection '
                'and try again.',
                style: muted,
              ),
            )
          else if (!loading && songs.isEmpty)
            Padding(
              key: const ValueKey('cloudEmpty'),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                searching
                    ? 'No cloud songs match your search.'
                    : 'Every song in the cloud is already on this phone.',
                style: muted,
              ),
            ),
          for (final song in songs)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CloudSongCard(song: song, cloud: cloud),
            ),
        ],
      ),
    );
  }
}

class _CloudSongCard extends StatelessWidget {
  const _CloudSongCard({required this.song, required this.cloud});

  final CloudSong song;
  final CloudLibraryController cloud;

  @override
  Widget build(BuildContext context) {
    final identity = SongIdentity.fromFileName(song.title);
    // The server's artist, once the song has been tagged, beats the one guessed
    // from the file name.
    final artist = song.artist ?? identity.artist;
    final textTheme = Theme.of(context).textTheme;
    final progress = cloud.progressOf(song.jobId);
    final error = cloud.errorOf(song.jobId);
    final seconds = song.durationSeconds;
    return Card(
      key: ValueKey('cloudSong-${song.jobId}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            SongCover(
              seed: identity.title,
              coverUrl: song.coverUrl,
              coverKey: song.jobId,
              genres: song.genres,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    identity.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _cardTitle(textTheme),
                  ),
                  if (artist != null)
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: _cardSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  if (song.genres.isNotEmpty)
                    Text(
                      song.genres.join(' · '),
                      key: ValueKey('cloudGenres-${song.jobId}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: ChordSyncColors.brand,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (seconds != null)
                    Text(
                      _SavedPracticeCardState._duration(seconds),
                      style: textTheme.bodySmall?.copyWith(
                        color: UploadPalette.secondaryText,
                      ),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        error,
                        key: ValueKey('cloudError-${song.jobId}'),
                        style: textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (progress != null)
              SizedBox(
                key: ValueKey('cloudProgress-${song.jobId}'),
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  value: progress > 0 ? progress : null,
                  strokeWidth: 3,
                ),
              )
            else
              FilledButton.tonal(
                key: ValueKey('downloadCloudSong-${song.jobId}'),
                onPressed: () => cloud.download(song),
                child: Text(error == null ? 'Download' : 'Retry'),
              ),
          ],
        ),
      ),
    );
  }
}
