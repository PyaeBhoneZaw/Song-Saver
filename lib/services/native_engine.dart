import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A failure reported by the on-device yt-dlp engine.
class NativeEngineException implements Exception {
  NativeEngineException(this.message, {this.cancelled = false});

  final String message;
  final bool cancelled;

  @override
  String toString() => message;
}

/// Talks to the yt-dlp/ffmpeg engine bundled in the Android app.
///
/// On iOS (and any platform without the channel) [isSupported] is false and
/// [initialize] simply reports false, so the app falls back to the resolver
/// server.
class NativeEngine {
  static const MethodChannel _methods = MethodChannel('songsaver/native');
  static const EventChannel _progressChannel = EventChannel(
    'songsaver/native/progress',
  );

  bool get isSupported => !kIsWeb && Platform.isAndroid;

  bool _ready = false;
  String? _version;
  String? _lastError;
  Future<bool>? _initializing;
  StreamSubscription<dynamic>? _progressSubscription;
  final Map<String, void Function(double)> _progressHandlers = {};

  bool get isReady => _ready;
  String? get version => _version;
  String? get lastError => _lastError;

  /// Extracts Python and ffmpeg on first use; safe to call repeatedly.
  Future<bool> initialize() async {
    if (!isSupported) return false;
    if (_ready) return true;

    final inFlight = _initializing;
    if (inFlight != null) return inFlight;

    final future = _initialize();
    _initializing = future;
    try {
      return await future;
    } finally {
      _initializing = null;
    }
  }

  Future<bool> _initialize() async {
    try {
      final result = await _methods.invokeMapMethod<String, dynamic>(
        'initialize',
      );
      _ready = result?['ready'] == true;
      _version = result?['version']?.toString();
      _lastError = _ready ? null : 'The engine did not report ready.';
      if (_ready) _listenForProgress();
    } on MissingPluginException {
      _lastError = 'The on-device engine is only available in the Android app.';
    } on PlatformException catch (error) {
      _lastError = error.message ?? error.code;
    } on Exception catch (error) {
      _lastError = error.toString();
    }
    return _ready;
  }

  Future<Map<String, dynamic>> resolve(String url) async {
    if (!await initialize()) {
      throw NativeEngineException(
        _lastError ?? 'The on-device engine is not available.',
      );
    }
    try {
      final result = await _methods.invokeMapMethod<String, dynamic>(
        'resolve',
        {'url': url},
      );
      if (result == null) {
        throw NativeEngineException('The engine returned no data.');
      }
      return result;
    } on MissingPluginException {
      throw NativeEngineException('The on-device engine is not available.');
    } on PlatformException catch (error) {
      throw NativeEngineException(_messageOf(error));
    }
  }

  /// Downloads [url] as MP3 and returns the path of the produced file.
  Future<String> download(
    String url,
    String requestId, {
    void Function(double progress)? onProgress,
  }) async {
    _listenForProgress();
    if (onProgress != null) _progressHandlers[requestId] = onProgress;

    try {
      final result = await _methods.invokeMapMethod<String, dynamic>(
        'download',
        {'url': url, 'requestId': requestId},
      );
      final path = result?['path']?.toString();
      if (path == null || path.isEmpty) {
        throw NativeEngineException('The engine did not return a file.');
      }
      return path;
    } on MissingPluginException {
      throw NativeEngineException('The on-device engine is not available.');
    } on PlatformException catch (error) {
      throw NativeEngineException(
        _messageOf(error),
        cancelled: error.code == 'cancelled',
      );
    } finally {
      _progressHandlers.remove(requestId);
    }
  }

  Future<void> cancel(String requestId) async {
    if (!isSupported) return;
    try {
      await _methods.invokeMethod<bool>('cancel', {'requestId': requestId});
    } on Exception {
      // The process may already have finished.
    }
  }

  /// Fetches the latest yt-dlp release; returns the new version when known.
  Future<String?> update() async {
    if (!await initialize()) return null;
    try {
      final result = await _methods.invokeMapMethod<String, dynamic>('update');
      _version = result?['version']?.toString() ?? _version;
      return _version;
    } on PlatformException catch (error) {
      _lastError = _messageOf(error);
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Triggers a media‑store scan so the file appears in music players.
  Future<void> scanFile(String path) async {
    if (!await initialize()) return;
    try {
      await _methods.invokeMethod<void>('scanFile', {'path': path});
    } on PlatformException catch (_) {
      // Best‑effort; failure to scan is not fatal.
    }
  }

  void _listenForProgress() {
    _progressSubscription ??= _progressChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is! Map) return;
        final id = event['id']?.toString();
        final progress = event['progress'];
        if (id == null || progress is! num) return;
        _progressHandlers[id]?.call(progress.toDouble());
      },
      onError: (_) {},
    );
  }

  String _messageOf(PlatformException error) {
    if (error.code == 'cancelled') return 'Cancelled.';
    final message = error.message?.trim();
    return message == null || message.isEmpty
        ? 'The on-device engine failed.'
        : message;
  }
}
