import '../../practice_timeline/data/shared_timeline.dart';

/// One finished song in the shared library, as the API lists it.
class CloudSong {
  const CloudSong({
    required this.jobId,
    required this.title,
    required this.createdAt,
    this.durationSeconds,
    this.artist,
    this.genres = const [],
    this.coverUrl,
    this.mine = false,
    this.hasVocalTracks = false,
  });

  factory CloudSong.fromJson(Map<String, dynamic> json, {bool mine = false}) =>
      CloudSong(
        jobId: json['job_id'] as String,
        title: json['title'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        durationSeconds: (json['duration_seconds'] as num?)?.toDouble(),
        artist: json['artist'] as String?,
        genres: _genres(json['genres']),
        coverUrl: _httpsOrNull(json['cover_url']),
        mine: mine,
        hasVocalTracks: json['has_vocal_tracks'] == true,
      );

  /// What the phone keeps between launches, in the shape the API sends.
  Map<String, Object?> toJson() => {
    'job_id': jobId,
    'title': title,
    'created_at': createdAt.toUtc().toIso8601String(),
    'duration_seconds': durationSeconds,
    'artist': artist,
    'genres': genres,
    'cover_url': coverUrl,
    'has_vocal_tracks': hasVocalTracks,
  };

  final String jobId;
  final String title;
  final DateTime createdAt;
  final double? durationSeconds;

  /// Who made the song, once the song has been tagged. Null before that.
  final String? artist;

  /// What kind of music it is (up to three), once the song has been tagged.
  final List<String> genres;

  /// A short-lived link to the song's cover image, or null when it has none.
  /// Only an https link is used: nothing is loaded in the clear.
  final String? coverUrl;

  /// True for a song the signed-in person analysed themselves, which only they
  /// can open. False for a song in the shared library.
  final bool mine;

  /// Whether the song's vocals can be turned up and down: its singing and
  /// the rest are kept as two tracks.
  final bool hasVocalTracks;

  static String? _httpsOrNull(Object? value) =>
      value is String && Uri.tryParse(value)?.scheme == 'https' ? value : null;

  static List<String> _genres(Object? value) => [
    if (value is List)
      for (final genre in value)
        if (genre is String && genre.isNotEmpty) genre,
  ];
}

/// A short-lived link to a song's audio. It carries its own permission, so it
/// is fetched with a plain client and never with the app's bearer token.
class CloudAudioLink {
  const CloudAudioLink({
    required this.url,
    required this.expiresInSeconds,
    this.fileType,
  });

  factory CloudAudioLink.fromJson(Map<String, dynamic> json) {
    final url = json['url'] as String;
    // A song's audio must travel encrypted, like an upload does.
    if (Uri.tryParse(url)?.scheme != 'https') {
      throw const FormatException('The audio link is not an https link.');
    }
    return CloudAudioLink(
      url: url,
      expiresInSeconds: (json['expires_in_seconds'] as num).toInt(),
      fileType: json['file_type'] as String?,
    );
  }

  final String url;
  final int expiresInSeconds;
  final String? fileType;
}

/// Short-lived links to a song's two vocal tracks: the singing on its own and
/// the song without it.
class VocalTrackLinks {
  const VocalTrackLinks({required this.vocals, required this.instrumental});

  factory VocalTrackLinks.fromJson(Map<String, dynamic> json) =>
      VocalTrackLinks(
        vocals: CloudAudioLink.fromJson(json['vocals'] as Map<String, dynamic>),
        instrumental: CloudAudioLink.fromJson(
          json['instrumental'] as Map<String, dynamic>,
        ),
      );

  final CloudAudioLink vocals;
  final CloudAudioLink instrumental;
}

/// The shared library routes: songs analysed by any token holder.
abstract interface class CloudLibraryApi {
  /// Every finished song, newest first.
  Future<List<CloudSong>> listSongs();

  /// The songs the signed-in person analysed, newest first. Nobody else's.
  Future<List<CloudSong>> listMySongs();

  Future<SharedTimeline> getSongTimeline(String jobId, {bool mine = false});

  Future<CloudAudioLink> getSongAudioLink(String jobId, {bool mine = false});

  /// Links to the song's vocal tracks. Throws an [AnalysisApiException] with
  /// code `vocal_tracks_not_found` when the song has none.
  Future<VocalTrackLinks> getVocalTrackLinks(String jobId, {bool mine = false});
}
