/// A Spotify track or playlist reference pulled out of a pasted link.
class SpotifyLink {
  const SpotifyLink({required this.id, required this.isPlaylist});

  /// The base-62 Spotify id, for example the `4uLU6hMCjMI75M1A2tKUQC` part of
  /// `https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC`.
  final String id;

  /// True for playlist links, false for a single track.
  final bool isPlaylist;

  String get pageUrl => isPlaylist
      ? 'https://open.spotify.com/playlist/$id'
      : 'https://open.spotify.com/track/$id';

  @override
  String toString() => pageUrl;
}

final RegExp _idPattern = RegExp(r'^[A-Za-z0-9]{10,}$');

/// Reads a Spotify track or playlist link.
///
/// Accepts `open.spotify.com` links (with or without a scheme, an `intl-xx`
/// locale segment, or an `/embed` segment) and `spotify:track:id` style URIs.
/// Returns null for anything else, including album, episode and artist links.
SpotifyLink? parseSpotifyLink(String input) {
  var raw = input.trim();
  if (raw.isEmpty) return null;

  final uriMatch = RegExp(
    r'^spotify:(track|playlist):([A-Za-z0-9]+)$',
    caseSensitive: false,
  ).firstMatch(raw);
  if (uriMatch != null) {
    final id = uriMatch.group(2)!;
    if (!_idPattern.hasMatch(id)) return null;
    return SpotifyLink(
      id: id,
      isPlaylist: uriMatch.group(1)!.toLowerCase() == 'playlist',
    );
  }

  final lower = raw.toLowerCase();
  if (!lower.contains('://')) {
    if (lower.startsWith('open.spotify.com') ||
        lower.startsWith('play.spotify.com') ||
        lower.startsWith('spotify.com')) {
      raw = 'https://$raw';
    } else {
      return null;
    }
  }

  final uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty) return null;
  if (!isSpotifyHost(uri.host)) return null;

  final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  for (var i = 0; i < segments.length - 1; i++) {
    final type = segments[i].toLowerCase();
    if (type != 'track' && type != 'playlist') continue;
    final id = segments[i + 1];
    if (!_idPattern.hasMatch(id)) return null;
    return SpotifyLink(id: id, isPlaylist: type == 'playlist');
  }
  return null;
}

/// True for `open.spotify.com`, `spotify.com` and their subdomains.
bool isSpotifyHost(String host) {
  final normalized = host.toLowerCase();
  return normalized == 'spotify.com' || normalized.endsWith('.spotify.com');
}

/// True for shortened links that must be followed before they can be parsed.
bool isSpotifyShortHost(String host) {
  final normalized = host.toLowerCase();
  return normalized == 'spotify.link' ||
      normalized.endsWith('.spotify.link') ||
      normalized == 'spotify.app.link' ||
      normalized.endsWith('.spotify.app.link');
}
