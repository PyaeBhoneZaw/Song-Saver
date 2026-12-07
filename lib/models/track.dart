/// Where a track should be downloaded from.
enum TrackEngine {
  /// A direct audio file URL, fetched over plain HTTP.
  direct,

  /// A page URL handled by the on-device yt-dlp engine.
  native,

  /// A URL returned by the resolver server.
  server,
}

/// A single downloadable song.
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.downloadUrl,
    this.artist = '',
    this.duration,
    this.thumbnail,
    this.pageUrl,
    this.engine = TrackEngine.server,
  });

  /// Identifier that is unique inside one resolve result (used for selection).
  final String id;
  final String title;
  final String artist;
  final Duration? duration;
  final String? thumbnail;

  /// The page the track was found on, when known.
  final String? pageUrl;

  /// The URL the downloader should use: an audio file for [TrackEngine.direct]
  /// and [TrackEngine.server], or a page URL (or `ytsearch1:` expression) for
  /// [TrackEngine.native].
  final String downloadUrl;

  final TrackEngine engine;

  String get displayTitle => title.trim().isEmpty ? 'Untitled' : title.trim();

  String get displayArtist => artist.trim();

  String get durationText {
    final value = duration;
    if (value == null || value.inSeconds <= 0) return '';
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  factory Track.fromJson(
    Map<String, dynamic> json, {
    String? fallbackUrl,
    String? id,
    TrackEngine engine = TrackEngine.server,
  }) {
    final seconds = json['duration'];
    final thumbnail = (json['thumbnail'] as String?)?.trim();
    return Track(
      id: id ?? (json['id'] ?? fallbackUrl ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artist: (json['artist'] ?? '').toString(),
      duration: seconds is num && seconds > 0
          ? Duration(seconds: seconds.round())
          : null,
      thumbnail: thumbnail == null || thumbnail.isEmpty ? null : thumbnail,
      pageUrl: json['page_url'] as String?,
      downloadUrl: (json['download_url'] ?? fallbackUrl ?? '').toString(),
      engine: engine,
    );
  }
}
