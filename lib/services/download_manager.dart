import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/track.dart';
import '../utils/filename.dart';
import 'app_settings.dart';
import 'native_engine.dart';

enum TaskStatus { queued, running, done, failed, cancelled }

/// One song in the download queue.
class DownloadTask {
  DownloadTask(this.track);

  static int _sequence = 0;

  final String id = 'task-${_sequence++}';
  final Track track;

  TaskStatus status = TaskStatus.queued;
  double progress = 0;
  String? filePath;
  String? error;
  CancelToken? cancelToken;

  bool get isFinished =>
      status == TaskStatus.done ||
      status == TaskStatus.failed ||
      status == TaskStatus.cancelled;

  String get fileName {
    final path = filePath;
    if (path == null || path.isEmpty) return '';
    return path.split(Platform.pathSeparator).last;
  }

  String get statusLabel {
    switch (status) {
      case TaskStatus.queued:
        return 'Waiting';
      case TaskStatus.running:
        return progress > 0
            ? 'Downloading ${(progress * 100).toStringAsFixed(0)}%'
            : 'Downloading…';
      case TaskStatus.done:
        return 'Saved · $fileName';
      case TaskStatus.failed:
        return error ?? 'Download failed';
      case TaskStatus.cancelled:
        return 'Cancelled';
    }
  }
}

class _TaskFailure implements Exception {
  const _TaskFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class _TaskCancelled implements Exception {
  const _TaskCancelled();
}

/// Downloads tracks one or two at a time and reports progress to the UI.
///
/// Tracks from the on-device engine go through yt-dlp/ffmpeg; direct and
/// server tracks are streamed over HTTP.
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.settings,
    this.native,
    this.maxConcurrent = 2,
  });

  final AppSettings settings;
  final NativeEngine? native;
  final int maxConcurrent;

  final List<DownloadTask> tasks = <DownloadTask>[];
  final Set<String> _reservedPaths = <String>{};

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 10),
    ),
  );

  Directory? _directory;
  int _active = 0;
  bool _pumping = false;

  /// Adds a track unless the same URL is already queued or downloading.
  void enqueue(Track track) {
    final alreadyQueued = tasks.any(
      (task) => task.track.downloadUrl == track.downloadUrl && !task.isFinished,
    );
    if (alreadyQueued) return;
    tasks.add(DownloadTask(track));
    notifyListeners();
    _pump();
  }

  void enqueueAll(Iterable<Track> tracks) {
    for (final track in tracks) {
      enqueue(track);
    }
  }

  void cancel(String taskId) {
    for (final task in tasks) {
      if (task.id != taskId) continue;
      if (task.status == TaskStatus.queued) {
        task.status = TaskStatus.cancelled;
        notifyListeners();
      } else if (task.status == TaskStatus.running) {
        if (_usesNativeEngine(task)) {
          unawaited(native!.cancel(task.id));
        }
        task.cancelToken?.cancel('Cancelled by user');
      }
      return;
    }
  }

  void retry(String taskId) {
    for (final task in tasks) {
      if (task.id != taskId) continue;
      if (task.status == TaskStatus.running ||
          task.status == TaskStatus.queued) {
        return;
      }
      task
        ..status = TaskStatus.queued
        ..progress = 0
        ..error = null
        ..filePath = null;
      notifyListeners();
      _pump();
      return;
    }
  }

  void remove(String taskId) {
    DownloadTask? task;
    for (final candidate in tasks) {
      if (candidate.id == taskId) {
        task = candidate;
        break;
      }
    }
    if (task == null) return;
    if (task.status == TaskStatus.running) {
      if (_usesNativeEngine(task)) {
        unawaited(native!.cancel(task.id));
      }
      task.cancelToken?.cancel('Removed by user');
    }
    tasks.remove(task);
    notifyListeners();
  }

  void clearFinished() {
    tasks.removeWhere((task) => task.isFinished);
    notifyListeners();
  }

  bool _usesNativeEngine(DownloadTask task) =>
      task.track.engine == TrackEngine.native && native != null;

  void _pump() {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_active < maxConcurrent) {
        DownloadTask? next;
        for (final task in tasks) {
          if (task.status == TaskStatus.queued) {
            next = task;
            break;
          }
        }
        if (next == null) break;
        _active++;
        unawaited(_run(next));
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _run(DownloadTask task) async {
    task
      ..status = TaskStatus.running
      ..progress = 0
      ..error = null
      ..cancelToken = CancelToken();
    notifyListeners();

    try {
      final file = _usesNativeEngine(task)
          ? await _downloadNatively(task)
          : await _downloadOverHttp(task);
      task
        ..filePath = file.path
        ..progress = 1
        ..status = TaskStatus.done;
    } on _TaskCancelled {
      task.status = TaskStatus.cancelled;
    } on _TaskFailure catch (failure) {
      task
        ..status = TaskStatus.failed
        ..error = failure.message;
    } on NativeEngineException catch (error) {
      task
        ..status = error.cancelled ? TaskStatus.cancelled : TaskStatus.failed
        ..error = error.cancelled ? null : error.message;
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        task.status = TaskStatus.cancelled;
      } else {
        task
          ..status = TaskStatus.failed
          ..error = _messageFor(error);
      }
    } catch (error) {
      task
        ..status = TaskStatus.failed
        ..error = error
            .toString()
            .replaceFirst('Exception: ', '')
            .replaceFirst('_TaskFailure: ', '');
    } finally {
      _active--;
      task.cancelToken = null;
      notifyListeners();
      _pump();
    }
  }

  Future<File> _downloadNatively(DownloadTask task) async {
    final engine = native!;
    final tempPath = await engine.download(
      task.track.downloadUrl,
      task.id,
      onProgress: (progress) {
        if (task.status != TaskStatus.running) return;
        task.progress = progress.clamp(0.0, 0.99);
        notifyListeners();
      },
    );

    final temporary = File(tempPath);
    if (!await temporary.exists()) {
      throw const _TaskFailure('The engine did not produce a file.');
    }

    final directory = await _targetDirectory();
    final target = await _uniqueTarget(
      directory,
      suggestedFileName(task.track),
      _extensionOfPath(tempPath),
    );

    try {
      await temporary.copy(target.path);
    } finally {
      await _deleteQuietly(temporary);
    }
    await _scanMedia(target);
    return target;
  }

  Future<File> _downloadOverHttp(DownloadTask task) async {
    final directory = await _targetDirectory();
    File? target;
    IOSink? sink;

    try {
      final response = await _dio.get<ResponseBody>(
        task.track.downloadUrl,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          headers: settings.headers,
          receiveTimeout: const Duration(minutes: 10),
        ),
        cancelToken: task.cancelToken,
      );

      final body = response.data;
      if (body == null) {
        throw const _TaskFailure('The server returned an empty response.');
      }

      final contentType =
          response.headers.value(Headers.contentTypeHeader) ?? '';
      final total = int.tryParse(
            response.headers.value(Headers.contentLengthHeader) ?? '',
          ) ??
          -1;
      target = await _uniqueTarget(
        directory,
        suggestedFileName(task.track),
        _extensionFor(contentType, task.track.downloadUrl),
      );

      sink = target.openWrite();
      var received = 0;
      await for (final chunk in body.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final value = (received / total).clamp(0.0, 1.0);
          if (value >= 1.0 || value - task.progress >= 0.01) {
            task.progress = value;
            notifyListeners();
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (await target.length() == 0) {
        throw const _TaskFailure('The downloaded file was empty.');
      }
      await _scanMedia(target);
      return target;
    } catch (_) {
      await _closeQuietly(sink);
      if (target != null) await _deleteQuietly(target);
      rethrow;
    }
  }

  Future<Directory> _targetDirectory() async {
    final cached = _directory;
    if (cached != null) return cached;

    if (Platform.isAndroid) {
      var granted = await Permission.manageExternalStorage.isGranted ||
          await Permission.storage.isGranted;
      if (!granted) {
        granted = await _requestStoragePermissions();
      }
      if (granted) {
        final downloads = Directory('/storage/emulated/0/SongSaver');
        try {
          await downloads.create(recursive: true);
          _directory = downloads;
          return downloads;
        } on FileSystemException {
          // Fall through to the app-private folder.
        }
      }
    }

    if (Platform.isAndroid) {
      // App-specific external storage: still visible to file managers without
      // needing the all-files permission.
      final external = await getExternalStorageDirectory();
      if (external != null) {
        final directory = Directory('${external.path}/SongSaver');
        await directory.create(recursive: true);
        _directory = directory;
        return directory;
      }
    }

    final base = await getApplicationDocumentsDirectory();
    final directory = Directory('${base.path}/SongSaver');
    await directory.create(recursive: true);
    _directory = directory;
    return directory;
  }

  Future<bool> _requestStoragePermissions() async {
    try {
      final manage = await Permission.manageExternalStorage.request();
      if (manage.isGranted) return true;
    } catch (_) {
      // Not available before Android 11.
    }
    try {
      final storage = await Permission.storage.request();
      if (storage.isGranted) return true;
    } catch (_) {
      // Ignore and fall back to the app directory.
    }
    return false;
  }

  Future<void> _scanMedia(File file) async {
    if (Platform.isAndroid && native != null) {
      try {
        await native!.scanFile(file.path);
      } catch (_) {
        // Best‑effort; failure to scan is not fatal.
      }
    }
  }

  Future<File> _uniqueTarget(
    Directory directory,
    String baseName,
    String extension,
  ) async {
    var counter = 1;
    while (true) {
      final suffix = counter == 1 ? '' : ' ($counter)';
      final file = File('${directory.path}/$baseName$suffix$extension');
      if (!_reservedPaths.contains(file.path) && !await file.exists()) {
        _reservedPaths.add(file.path);
        return file;
      }
      counter++;
    }
  }

  static String _extensionOfPath(String path) {
    final dot = path.lastIndexOf('.');
    final separator = path.lastIndexOf(Platform.pathSeparator);
    if (dot <= separator || dot == path.length - 1) return '.mp3';
    return path.substring(dot).toLowerCase();
  }

  static String _extensionFor(String contentType, String url) {
    final type = contentType.split(';').first.trim().toLowerCase();
    switch (type) {
      case 'audio/mpeg':
      case 'audio/mp3':
        return '.mp3';
      case 'audio/mp4':
      case 'audio/x-m4a':
      case 'audio/m4a':
        return '.m4a';
      case 'audio/webm':
        return '.webm';
      case 'audio/ogg':
      case 'audio/opus':
        return '.ogg';
      case 'audio/aac':
        return '.aac';
      case 'audio/flac':
      case 'audio/x-flac':
        return '.flac';
    }

    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    for (final extension in const [
      '.mp3',
      '.m4a',
      '.aac',
      '.ogg',
      '.oga',
      '.opus',
      '.wav',
      '.flac',
      '.weba',
    ]) {
      if (path.endsWith(extension)) return extension;
    }
    return '.mp3';
  }

  static String _messageFor(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The server took too long to respond.';
      case DioExceptionType.connectionError:
        return 'Could not connect to the server.';
      case DioExceptionType.badResponse:
        final code = error.response?.statusCode;
        return code == null
            ? 'The download failed.'
            : 'The server answered HTTP $code for this track.';
      case DioExceptionType.badCertificate:
        return 'The server certificate could not be verified.';
      case DioExceptionType.cancel:
        return 'Cancelled.';
      default:
        return error.message ?? 'The download failed.';
    }
  }

  static Future<void> _closeQuietly(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {
      // The sink may already be closed after a failed write.
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort cleanup of a partial download.
    }
  }
}
