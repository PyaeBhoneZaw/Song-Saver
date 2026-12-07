import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/track.dart';
import 'app_settings.dart';
import 'native_engine.dart';
import 'spotify_link.dart';

/// A resolve problem that can be shown to the user as-is.
class ResolveFailure implements Exception {
  ResolveFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class ResolveResult {
  const ResolveResult({
    required this.title,
    required this.tracks,
    this.isPlaylist = false,
  });

  final String title;
  final List<Track> tracks;
  final bool isPlaylist;
}

/// Resolves links into [Track]s.
///
/// 1. Spotify track and playlist links are read through Spotify's public
///    metadata endpoints, then matched to the same song on YouTube, because
///    Spotify's own audio is DRM protected.
/// 2. Direct audio links become a single track on-device.
/// 3. Page links go to the on-device yt-dlp engine when it is available.
/// 4. Otherwise they go to the resolver server, when one is configured.
class Resolver {
  Resolver({Dio? dio, this.native})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 120),
            ),
          );

  final Dio _dio;
  final NativeEngine? native;

  static final RegExp _audioExtension = RegExp(
    r'\.(mp3|m4a|aac|ogg|oga|opus|wav|flac|weba)$',
    caseSensitive: false,
  );

  /// Spotify audio is never downloaded: [SpotifyLink] handling swaps in a
  /// YouTube match. The remaining entries really are DRM-only.
  static const Set<String> _drmHosts = {
    'music.apple.com',
    'deezer.com',
    'tidal.com',
    'music.amazon.com',
  };

  static const int _maxSpotifyTracks = 100;

  String? _spotifyToken;
  String? _spotifyTokenClientId;
  DateTime? _spotifyTokenExpiry;

  Future<ResolveResult> resolve(String input, AppSettings settings) async {
    var raw = input.trim();
    if (raw.isEmpty) {
      throw ResolveFailure('Paste a song or playlist link first.');
    }

    // Spotify URIs and links (including links without a scheme) are read
    // before the generic URL checks.
    final spotify = parseSpotifyLink(raw);
    if (spotify != null) {
      return _resolveSpotify(spotify, settings);
    }

    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(raw)) {
      if (!raw.contains('.') || raw.contains(' ')) {
        throw ResolveFailure(
          'That does not look like a link. It should start with https://',
        );
      }
      raw = 'https://$raw';
    }

    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      throw ResolveFailure(
        'That link could not be parsed. Check it and try again.',
      );
    }

    final host = uri.host.toLowerCase();

    // spotify.link/... short links need one redirect hop first.
    if (isSpotifyShortHost(host)) {
      final expanded = await _expandSpotifyLink(raw);
      final link = parseSpotifyLink(expanded);
      if (link == null) {
        throw ResolveFailure(
          'That shortened Spotify link did not lead to a track or playlist.',
        );
      }
      return _resolveSpotify(link, settings);
    }

    if (isSpotifyHost(host)) {
      throw ResolveFailure(
        'Only Spotify track and playlist links are supported. Open the song '
        'in Spotify, tap Share → Copy link, and paste that.',
      );
    }

    // A direct link to an audio file needs no engine at all.
    if (_audioExtension.hasMatch(uri.path)) {
      final fileName = uri.pathSegments.isEmpty
          ? 'track'
          : Uri.decodeComponent(uri.pathSegments.last);
      final title = fileName
          .replaceAll(RegExp(r'\.[^.]+$'), '')
          .replaceAll(RegExp(r'[_-]+'), ' ')
          .trim();
      return ResolveResult(
        title: title.isEmpty ? 'Audio file' : title,
        tracks: [
          Track(
            id: raw,
            title: title.isEmpty ? 'Audio file' : title,
            downloadUrl: raw,
            pageUrl: raw,
            engine: TrackEngine.direct,
          ),
        ],
      );
    }

    if (_isDrmHost(host)) {
      throw ResolveFailure(
        'Apple Music, Deezer, Tidal and Amazon Music are DRM protected, so '
        'their links cannot be converted. Spotify track and playlist links '
        'are matched to YouTube instead; otherwise paste a YouTube, '
        'SoundCloud, Bandcamp or direct audio link.',
      );
    }

    final engine = native;
    final engineReady = engine != null && await engine.initialize();

    if (engineReady) {
      try {
        final payload = await engine.resolve(raw);
        return _parsePayload(payload, TrackEngine.native);
      } on NativeEngineException catch (error) {
        // Fall back to the server when one is configured.
        if (!settings.isConfigured) throw ResolveFailure(error.message);
      }
    }

    if (!settings.isConfigured) {
      if (engine != null && engine.isSupported) {
        throw ResolveFailure(
          'The on-device engine is not available right now'
          '${engine.lastError == null ? '' : ' (${engine.lastError})'}, and no '
          'resolver server is set. Open Settings to retry or add a server.',
        );
      }
      throw ResolveFailure(
        'Page links are converted by the resolver server on this platform. '
        'Start it (see server/README.md) and add its address in Settings. '
        'Direct .mp3 links work without it.',
      );
    }

    return _resolveWithServer(raw, settings);
  }

  // ---------------------------------------------------------------------
  // Spotify
  // ---------------------------------------------------------------------

  Future<ResolveResult> _resolveSpotify(
    SpotifyLink link,
    AppSettings settings,
  ) async {
    final engine = native;
    if (engine == null || !await engine.initialize()) {
      throw ResolveFailure(
        'Spotify links are matched to YouTube by the on-device engine, which '
        'is only available in the Android app.',
      );
    }

    if (link.isPlaylist) {
      return _resolveSpotifyPlaylist(link, settings);
    }
    return _resolveSpotifyTrack(link, settings, engine);
  }

  Future<ResolveResult> _resolveSpotifyTrack(
    SpotifyLink link,
    AppSettings settings,
    NativeEngine engine,
  ) async {
    final meta = await _spotifyTrackMetadata(link.id, settings);
    if (meta == null) {
      throw ResolveFailure(
        'That Spotify track could not be read. Check your connection and try '
        'again.',
      );
    }

    if (settings.hasSpotifyCredentials && meta.artist.isNotEmpty) {
      final track = Track(
        id: 'spotify-0',
        title: meta.title,
        artist: meta.artist,
        duration: meta.duration,
        thumbnail: meta.thumbnail,
        pageUrl: link.pageUrl,
        downloadUrl: _youtubeSearch(meta.artist, meta.title),
        engine: TrackEngine.native,
      );
      return ResolveResult(title: meta.title, tracks: [track]);
    }

    // Without API credentials, look up the best YouTube match now so the
    // artist and duration can be shown before anything is downloaded.
    Map<String, dynamic> payload;
    try {
      payload = await engine.resolve(_youtubeSearch(meta.artist, meta.title));
    } on NativeEngineException catch (error) {
      throw ResolveFailure(error.message);
    }

    final match = _parsePayload(payload, TrackEngine.native).tracks.first;
    var artist = meta.artist;
    if (artist.isEmpty) artist = match.artist;
    if (artist.isEmpty) artist = _artistFromTitle(match.title);

    final track = Track(
      id: 'spotify-0',
      title: meta.title,
      artist: artist,
      duration: meta.duration ?? match.duration,
      thumbnail: meta.thumbnail ?? match.thumbnail,
      pageUrl: match.pageUrl,
      downloadUrl: match.downloadUrl,
      engine: TrackEngine.native,
    );
    return ResolveResult(title: meta.title, tracks: [track]);
  }

  Future<ResolveResult> _resolveSpotifyPlaylist(
    SpotifyLink link,
    AppSettings settings,
  ) async {
    final playlist = settings.hasSpotifyCredentials
        ? await _spotifyPlaylistFromApi(link.id, settings)
        : await _spotifyPlaylistFromEmbed(link.id);

    if (playlist == null) {
      throw ResolveFailure(
        'That Spotify playlist could not be read. Add a free Spotify Client ID '
        'and Secret in Settings → Spotify, or paste the track links one by '
        'one.',
      );
    }
    if (playlist.tracks.isEmpty) {
      throw ResolveFailure('That Spotify playlist has no playable tracks.');
    }

    return ResolveResult(
      title: playlist.title,
      tracks: playlist.tracks,
      isPlaylist: playlist.tracks.length > 1,
    );
  }

  /// Exact track details from the Spotify Web API, when credentials are set.
  ///
  /// Falls back to oEmbed/embed data so a single track link still works
  /// without a Spotify app, and a bad credential pair does not break it.
  Future<_SpotifyMeta?> _spotifyTrackMetadata(
    String id,
    AppSettings settings,
  ) async {
    if (settings.hasSpotifyCredentials) {
      try {
        final json = await _spotifyApiGet('/tracks/$id', settings);
        final track = _trackFromSpotifyJson(json, index: 0);
        if (track != null) {
          return _SpotifyMeta(
            title: track.title,
            artist: track.artist,
            duration: track.duration,
            thumbnail: track.thumbnail,
          );
        }
      } on ResolveFailure {
        // Fall through to the public metadata below.
      }
    }

    String? title;
    String? thumbnail;
    final oembed = await _spotifyOEmbed('track', id);
    if (oembed != null) {
      title = _cleanText(oembed['title']);
      thumbnail = _cleanText(oembed['thumbnail_url']);
    }

    final entity = await _spotifyEmbedEntity('track', id);
    final artist = _cleanText(entity?['subtitle']) ?? '';
    if (title == null || title.isEmpty) {
      title = _cleanText(entity?['name']);
    }
    thumbnail ??= _spotifyImage(entity);

    if (title == null || title.isEmpty) return null;
    return _SpotifyMeta(
      title: title,
      artist: artist,
      duration: _spotifyDuration(entity?['duration']),
      thumbnail: thumbnail,
    );
  }

  Future<_SpotifyPlaylist> _spotifyPlaylistFromApi(
    String id,
    AppSettings settings,
  ) async {
    final json = await _spotifyApiGet('/playlists/$id', settings);
    final title = _cleanText(json['name']) ?? 'Spotify playlist';

    final tracks = <Track>[];
    var page = _playlistPage(json);
    _collectPlaylistTracks(page, tracks);

    var next = _nextPageUrl(page);
    final seenPages = <String>{};
    while (next != null &&
        tracks.length < _maxSpotifyTracks &&
        seenPages.add(next)) {
      final nextPage = await _spotifyApiGetUrl(next, settings);
      _collectPlaylistTracks(nextPage, tracks);
      next = _nextPageUrl(nextPage);
    }

    return _SpotifyPlaylist(title: title, tracks: tracks);
  }

  /// Reads the public embed page, which lists a playlist's tracks without any
  /// credentials. Spotify limits this by region, so failures are soft.
  Future<_SpotifyPlaylist?> _spotifyPlaylistFromEmbed(String id) async {
    final entity = await _spotifyEmbedEntity('playlist', id);
    if (entity == null) return null;

    final title =
        _cleanText(entity['name']) ??
        _cleanText(entity['title']) ??
        'Spotify playlist';
    final list = entity['trackList'] ?? entity['tracks'];
    if (list is! List) return null;

    final playlistArt = _spotifyImage(entity);
    final tracks = <Track>[];
    for (final item in list) {
      if (tracks.length >= _maxSpotifyTracks) break;
      if (item is! Map) continue;

      final name = _cleanText(item['title'] ?? item['name']);
      if (name == null || name.isEmpty) continue;
      final artist = _cleanText(item['subtitle'] ?? item['artist']) ?? '';

      tracks.add(
        Track(
          id: 'spotify-${tracks.length}',
          title: name,
          artist: artist,
          duration: _spotifyDuration(item['duration']),
          thumbnail: _spotifyImage(item) ?? playlistArt,
          downloadUrl: _youtubeSearch(artist, name),
          engine: TrackEngine.native,
        ),
      );
    }

    return _SpotifyPlaylist(title: title, tracks: tracks);
  }

  Future<Map<String, dynamic>?> _spotifyOEmbed(String type, String id) async {
    try {
      final response = await _dio.get<dynamic>(
        'https://open.spotify.com/oembed',
        queryParameters: {'url': 'https://open.spotify.com/$type/$id'},
        options: Options(
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (response.statusCode != 200) return null;
      final data = response.data;
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _spotifyEmbedEntity(
    String type,
    String id,
  ) async {
    try {
      final response = await _dio.get<String>(
        'https://open.spotify.com/embed/$type/$id',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 20),
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
            'Accept-Language': 'en-US,en;q=0.9',
          },
        ),
      );
      final body = response.data;
      if (response.statusCode != 200 || body == null) return null;

      final match = RegExp(
        r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>',
        dotAll: true,
      ).firstMatch(body);
      if (match == null) return null;

      final decoded = jsonDecode(match.group(1)!);
      final pageProps = _digMap(decoded, const ['props', 'pageProps']);
      final status = pageProps?['status'];
      if (status is num && status != 200) return null;

      final entity = _digMap(pageProps, const ['state', 'data', 'entity']);
      if (entity != null && entity.isNotEmpty) return entity;

      return _findEntityWithTracks(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _spotifyApiGet(
    String path,
    AppSettings settings,
  ) {
    return _spotifyApiGetUrl('https://api.spotify.com/v1$path', settings);
  }

  Future<Map<String, dynamic>> _spotifyApiGetUrl(
    String url,
    AppSettings settings, {
    bool retry = true,
  }) async {
    final token = await _spotifyAccessToken(settings);
    Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {'Authorization': 'Bearer $token'},
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
    } on DioException catch (error) {
      throw ResolveFailure(_spotifyNetworkMessage(error));
    }

    if (response.statusCode == 401 && retry) {
      _spotifyToken = null;
      return _spotifyApiGetUrl(url, settings, retry: false);
    }
    if (response.statusCode == 404) {
      throw ResolveFailure('That Spotify link could not be found.');
    }
    if (response.statusCode != 200) {
      throw ResolveFailure('Spotify returned HTTP ${response.statusCode}.');
    }

    final data = response.data;
    if (data is! Map) {
      throw ResolveFailure('Spotify returned an unexpected response.');
    }
    return Map<String, dynamic>.from(data);
  }

  Future<String> _spotifyAccessToken(AppSettings settings) async {
    final clientId = settings.spotifyClientId.trim();
    final secret = settings.spotifyClientSecret.trim();
    if (clientId.isEmpty || secret.isEmpty) {
      throw ResolveFailure(
        'Add a Spotify Client ID and Secret in Settings → Spotify.',
      );
    }

    final cached = _spotifyToken;
    final expiry = _spotifyTokenExpiry;
    if (cached != null &&
        _spotifyTokenClientId == clientId &&
        expiry != null &&
        DateTime.now().isBefore(expiry)) {
      return cached;
    }

    final basic = base64Encode(utf8.encode('$clientId:$secret'));
    Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        'https://accounts.spotify.com/api/token',
        data: {'grant_type': 'client_credentials'},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {'Authorization': 'Basic $basic'},
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
    } on DioException catch (error) {
      throw ResolveFailure(_spotifyNetworkMessage(error));
    }

    if (response.statusCode == 400 ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      throw ResolveFailure(
        'Spotify rejected the Client ID or Secret. Check Settings → Spotify.',
      );
    }
    if (response.statusCode != 200) {
      throw ResolveFailure(
        'Spotify sign-in returned HTTP ${response.statusCode}.',
      );
    }

    final data = response.data;
    final token = data is Map ? data['access_token'] : null;
    if (token == null || token.toString().isEmpty) {
      throw ResolveFailure('Spotify did not return an access token.');
    }

    final expiresIn = data is Map ? data['expires_in'] : null;
    final seconds = expiresIn is num && expiresIn > 60
        ? expiresIn.toInt()
        : 3600;
    _spotifyToken = token.toString();
    _spotifyTokenClientId = clientId;
    _spotifyTokenExpiry = DateTime.now().add(Duration(seconds: seconds - 30));
    return _spotifyToken!;
  }

  Future<String> _expandSpotifyLink(String url) async {
    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          followRedirects: true,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );

      final finalUrl = response.realUri.toString();
      if (parseSpotifyLink(finalUrl) != null) return finalUrl;

      // Some short links use a meta refresh instead of an HTTP redirect.
      final body = response.data;
      if (body is String) {
        final page = RegExp(
          r'https?://open\.spotify\.com/(?:intl-[a-z-]+/)?(?:track|playlist)/[A-Za-z0-9]+',
          caseSensitive: false,
        ).firstMatch(body);
        if (page != null) return page.group(0)!;

        final uri = RegExp(
          r'spotify:(?:track|playlist):[A-Za-z0-9]+',
          caseSensitive: false,
        ).firstMatch(body);
        if (uri != null) return uri.group(0)!;
      }

      return finalUrl;
    } on DioException catch (error) {
      throw ResolveFailure(_spotifyNetworkMessage(error));
    }
  }

  Track? _trackFromSpotifyJson(
    Map<String, dynamic> json, {
    required int index,
  }) {
    final type = _cleanText(json['type']);
    if (type != null && type != 'track') return null;

    final title = _cleanText(json['name']);
    if (title == null || title.isEmpty) return null;

    final artist = _artistString(json['artists']);
    final spotifyId = _cleanText(json['id']);

    String? thumbnail;
    final album = json['album'];
    if (album is Map) thumbnail = _spotifyImage(album);
    thumbnail ??= _spotifyImage(json);

    Duration? duration;
    final durationMs = json['duration_ms'];
    if (durationMs is num && durationMs > 0) {
      duration = Duration(milliseconds: durationMs.round());
    }

    return Track(
      id: 'spotify-$index',
      title: title,
      artist: artist,
      duration: duration,
      thumbnail: thumbnail,
      pageUrl: spotifyId == null
          ? null
          : 'https://open.spotify.com/track/$spotifyId',
      downloadUrl: _youtubeSearch(artist, title),
      engine: TrackEngine.native,
    );
  }

  void _collectPlaylistTracks(Map<String, dynamic>? page, List<Track> out) {
    if (page == null) return;
    final items = page['items'];
    if (items is! List) return;

    for (final item in items) {
      if (out.length >= _maxSpotifyTracks) break;
      if (item is! Map) continue;

      // The Web API has used both `track` and `item` for playlist entries.
      final track = item['track'] ?? item['item'];
      if (track is! Map) continue;

      final mapped = _trackFromSpotifyJson(
        Map<String, dynamic>.from(track),
        index: out.length,
      );
      if (mapped != null) out.add(mapped);
    }
  }

  Map<String, dynamic>? _playlistPage(Map<String, dynamic> json) {
    for (final key in const ['tracks', 'items']) {
      final value = json[key];
      if (value is Map) return Map<String, dynamic>.from(value);
      if (value is List) return {'items': value};
    }
    return null;
  }

  String? _nextPageUrl(Map<String, dynamic>? page) {
    final next = page?['next'];
    return next is String && next.isNotEmpty ? next : null;
  }

  static String _youtubeSearch(String artist, String title) {
    final name = artist.trim();
    final song = title.trim();
    final query = name.isEmpty ? song : '$name $song';
    return 'ytsearch1:$query';
  }

  static String? _cleanText(dynamic value) {
    if (value == null) return null;
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? null : text;
  }

  static String _artistString(dynamic artists) {
    if (artists is! List) return '';
    final names = artists
        .map((artist) => artist is Map ? _cleanText(artist['name']) : null)
        .whereType<String>()
        .toList(growable: false);
    return names.join(', ');
  }

  /// Last-resort artist guess from a YouTube title like `Artist - Song`.
  static String _artistFromTitle(String title) {
    final match = RegExp(r'\s+[-–—]\s+').firstMatch(title);
    if (match == null || match.start == 0) return '';
    final artist = title.substring(0, match.start).trim();
    return artist.length <= 60 ? artist : '';
  }

  /// Picks the largest URL out of Spotify's `images`, `album.images` or
  /// `coverArt.sources` shapes.
  static String? _spotifyImage(dynamic node) {
    if (node is! Map) return null;

    final candidates = <Map>[];
    void addAll(dynamic list) {
      if (list is! List) return;
      for (final item in list) {
        if (item is Map) candidates.add(item);
      }
    }

    final coverArt = node['coverArt'];
    if (coverArt is Map) addAll(coverArt['sources']);
    addAll(node['images']);
    final album = node['album'];
    if (album is Map) addAll(album['images']);

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final aw = a['width'] is num ? (a['width'] as num) : 0;
      final bw = b['width'] is num ? (b['width'] as num) : 0;
      return bw.compareTo(aw);
    });

    final url = candidates.first['url'];
    return url is String && url.trim().isNotEmpty ? url.trim() : null;
  }

  /// Playlist embed entries report durations in milliseconds; single-track
  /// embeds sometimes use seconds, so pick whichever looks plausible.
  static Duration? _spotifyDuration(dynamic value) {
    if (value is! num || value <= 0) return null;
    final milliseconds = value > 10000 ? value : value * 1000;
    return Duration(milliseconds: milliseconds.round());
  }

  static Map<String, dynamic>? _digMap(dynamic node, List<String> path) {
    dynamic current = node;
    for (final key in path) {
      if (current is! Map) return null;
      current = current[key];
    }
    return current is Map ? Map<String, dynamic>.from(current) : null;
  }

  static Map<String, dynamic>? _findEntityWithTracks(dynamic node) {
    if (node is Map) {
      if (node['trackList'] is List) {
        return Map<String, dynamic>.from(node);
      }
      for (final value in node.values) {
        final found = _findEntityWithTracks(value);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final value in node) {
        final found = _findEntityWithTracks(value);
        if (found != null) return found;
      }
    }
    return null;
  }

  static String _spotifyNetworkMessage(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Spotify took too long to answer. Try again.';
      case DioExceptionType.connectionError:
        return 'Could not reach Spotify. Check your connection.';
      case DioExceptionType.badCertificate:
        return 'The Spotify certificate could not be verified.';
      default:
        return 'The Spotify request failed.';
    }
  }

  // ---------------------------------------------------------------------
  // Server / helpers
  // ---------------------------------------------------------------------

  Future<ResolveResult> _resolveWithServer(
    String url,
    AppSettings settings,
  ) async {
    Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        '${settings.baseUrl}/resolve',
        data: {'url': url},
        options: Options(
          headers: settings.headers,
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (error) {
      throw ResolveFailure(_networkMessage(error, settings.baseUrl));
    }

    if (response.statusCode != 200) {
      throw ResolveFailure(
        _detailOf(response.data) ??
            'The resolver returned HTTP ${response.statusCode}.',
      );
    }

    final data = response.data;
    if (data is! Map) {
      throw ResolveFailure('The resolver returned an unexpected response.');
    }

    return _parsePayload(data, TrackEngine.server);
  }

  ResolveResult _parsePayload(Map data, TrackEngine engine) {
    final rawTracks = data['tracks'];
    if (rawTracks is! List || rawTracks.isEmpty) {
      throw ResolveFailure('No tracks were found behind that link.');
    }

    final tracks = <Track>[];
    for (var i = 0; i < rawTracks.length; i++) {
      final item = rawTracks[i];
      if (item is! Map) continue;
      final track = Track.fromJson(
        item.map((key, value) => MapEntry(key.toString(), value)),
        id: 't$i',
        engine: engine,
      );
      if (track.downloadUrl.isEmpty) continue;
      tracks.add(track);
    }

    if (tracks.isEmpty) {
      throw ResolveFailure('No playable tracks were found behind that link.');
    }

    final title = (data['title'] ?? '').toString().trim();
    final kind = (data['kind'] ?? '').toString();
    return ResolveResult(
      title: title.isEmpty ? '${tracks.length} tracks' : title,
      tracks: tracks,
      isPlaylist: kind == 'playlist' || tracks.length > 1,
    );
  }

  Future<bool> ping(AppSettings settings) async {
    try {
      final response = await _dio.get<dynamic>(
        '${settings.baseUrl}/health',
        options: Options(
          headers: settings.headers,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      return response.statusCode == 200;
    } on DioException {
      return false;
    }
  }

  static bool _isDrmHost(String host) {
    final normalized = host.toLowerCase();
    return _drmHosts.any(
      (drm) => normalized == drm || normalized.endsWith('.$drm'),
    );
  }

  static String? _detailOf(dynamic data) {
    if (data is Map && data['detail'] != null) {
      final detail = data['detail'];
      return detail is String ? detail : detail.toString();
    }
    if (data is String && data.trim().isNotEmpty) return data;
    return null;
  }

  static String _networkMessage(DioException error, String baseUrl) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The resolver at $baseUrl took too long to answer.';
      case DioExceptionType.connectionError:
        return 'Could not reach the resolver at $baseUrl. Check the address, '
            'that the server is running, and that both devices are on the '
            'same network.';
      case DioExceptionType.badCertificate:
        return 'The resolver certificate could not be verified.';
      default:
        return error.message ?? 'The resolve request failed.';
    }
  }
}

class _SpotifyMeta {
  const _SpotifyMeta({
    required this.title,
    required this.artist,
    this.duration,
    this.thumbnail,
  });

  final String title;
  final String artist;
  final Duration? duration;
  final String? thumbnail;
}

class _SpotifyPlaylist {
  const _SpotifyPlaylist({required this.title, required this.tracks});

  final String title;
  final List<Track> tracks;
}
