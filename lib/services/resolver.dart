import 'package:dio/dio.dart';

import '../models/track.dart';
import 'app_settings.dart';
import 'native_engine.dart';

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
/// 1. Direct audio links become a single track on-device.
/// 2. Page links go to the on-device yt-dlp engine when it is available.
/// 3. Otherwise they go to the resolver server, when one is configured.
class Resolver {
  Resolver({Dio? dio, this.native})
      : _dio = dio ??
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

  static const Set<String> _drmHosts = {
    'spotify.com',
    'open.spotify.com',
    'music.apple.com',
    'deezer.com',
    'tidal.com',
    'music.amazon.com',
  };

  Future<ResolveResult> resolve(String input, AppSettings settings) async {
    var raw = input.trim();
    if (raw.isEmpty) {
      throw ResolveFailure('Paste a song or playlist link first.');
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

    if (_isDrmHost(uri.host)) {
      throw ResolveFailure(
        'Spotify, Apple Music, Deezer and Tidal are DRM protected, so their '
        'links cannot be converted. Paste a YouTube, SoundCloud, Bandcamp or '
        'direct audio link instead.',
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
