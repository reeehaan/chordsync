import 'package:flutter/material.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../../../design_system/pressable_scale.dart';
import '../../practice_timeline/data/song_identity.dart';
import '../application/analyzed_practice_session.dart';
import '../data/embedded_cover_art.dart';
import 'cover_tile.dart';

/// The espresso card at the top of Home: the song the person practised last,
/// how far in they are, its first chords and a Resume button.
class ContinuePractisingCard extends StatelessWidget {
  const ContinuePractisingCard({
    super.key,
    required this.title,
    required this.length,
    required this.cover,
    required this.onResume,
    this.artist,
    this.chords = const [],
    this.position,
  });

  /// The card for one saved song. [position] is where the person stopped; with
  /// none the bar stays empty.
  factory ContinuePractisingCard.fromSession(
    AnalyzedPracticeSession session, {
    Key? key,
    required VoidCallback onResume,
    Duration? position,
  }) {
    final identity = SongIdentity.fromFileName(session.title);
    return ContinuePractisingCard(
      key: key,
      title: identity.title,
      artist: identity.artist,
      length: Duration(milliseconds: (session.timeline.endTime * 1000).round()),
      position: position,
      chords: firstChords(session, 4),
      cover: CoverTile(
        future: EmbeddedCoverArt.read(session.audioFile),
        seed: identity.title,
        size: 76,
      ),
      onResume: onResume,
    );
  }

  final String title;
  final String? artist;
  final Duration length;
  final Duration? position;
  final List<String> chords;
  final Widget cover;
  final VoidCallback onResume;

  /// Pale peach drawn on the espresso card, in both palettes.
  static const _onCard = Color(0xFFF5E1D2);
  static const _onCardMuted = Color(0xFFBBA894);

  /// The first [limit] different chords in the order they are played.
  static List<String> firstChords(AnalyzedPracticeSession session, int limit) {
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

  static String _clock(Duration time) {
    final seconds = time.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    // A stored position can be stale once a song is re-analysed shorter, so
    // never show or use more elapsed time than the song actually has.
    final played = position == null
        ? null
        : position! > length
        ? length
        : position;
    final fraction = played == null || length.inMilliseconds == 0
        ? 0.0
        : (played.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
    return Semantics(
      container: true,
      label: 'Continue practising $title${artist == null ? '' : ' by $artist'}',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ChordSyncColors.brandDark,
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [
            BoxShadow(
              color: Color(0x472B201B),
              blurRadius: 24,
              spreadRadius: -4,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  cover,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'CONTINUE PRACTISING',
                          style: textTheme.labelSmall?.copyWith(
                            fontFamily: ChordSyncTypography.bodyFamily,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                            color: ChordSyncColors.brandAccent,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.headlineSmall?.copyWith(
                            color: _onCard,
                          ),
                        ),
                        if (artist != null)
                          Text(
                            artist!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              color: _onCardMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  backgroundColor: const Color(0x2EF5E1D2),
                  color: ChordSyncColors.brandAccent,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      played == null ? 'Ready to play' : _clock(played),
                      style: textTheme.labelSmall?.copyWith(
                        fontFamily: ChordSyncTypography.bodyFamily,
                        color: _onCardMuted,
                      ),
                    ),
                  ),
                  Text(
                    _clock(length),
                    style: textTheme.labelSmall?.copyWith(
                      fontFamily: ChordSyncTypography.bodyFamily,
                      color: _onCardMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final chord in chords) _Chord(chord)],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ResumeButton(onPressed: onResume),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chord extends StatelessWidget {
  const _Chord(this.chord);

  final String chord;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x1AF5E1D2),
        border: Border.all(color: const Color(0x38F5E1D2)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          chord,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: ContinuePractisingCard._onCard,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _ResumeButton extends StatelessWidget {
  const _ResumeButton({required this.onPressed});

  final VoidCallback onPressed;

  static const _peach = Color(0xFFFFD9A8);
  static const _onPeach = Color(0xFF2B1A12);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Resume',
      child: ExcludeSemantics(
        child: PressableScale(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              Haptics.light();
              onPressed();
            },
            child: Container(
              height: 44,
              padding: const EdgeInsets.fromLTRB(14, 0, 18, 0),
              decoration: BoxDecoration(
                color: _peach,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow_rounded, color: _onPeach),
                  const SizedBox(width: 4),
                  Text(
                    'Resume',
                    style: Theme.of(
                      context,
                    ).textTheme.labelLarge?.copyWith(color: _onPeach),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
