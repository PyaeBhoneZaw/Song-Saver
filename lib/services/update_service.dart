import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class UpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String releaseTitle;
  final String releaseNotes;
  final String downloadUrl;
  final int apkSize;
  final bool hasUpdate;

  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseTitle,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.apkSize,
    required this.hasUpdate,
  });
}

enum UpdateProgressStatus {
  idle,
  downloading,
  installing,
  alreadyRunning,
  permissionNotGranted,
  error,
}

class UpdateProgress {
  final UpdateProgressStatus status;
  final int progressPercent;
  final String? message;

  const UpdateProgress({
    required this.status,
    this.progressPercent = 0,
    this.message,
  });
}

class UpdateService {
  static const String githubOwner = 'PyaeBhoneZaw';
  static const String githubRepo = 'Song-Saver';
  static const String _releasesUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';

  static Future<UpdateInfo?> checkForUpdate() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;

      final response = await http.get(
        Uri.parse(_releasesUrl),
        headers: {
          'Accept': 'application/vnd.github.v3+json',
          'User-Agent': 'SongSaver/$currentVersion',
        },
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        debugPrint(
            'UpdateService: GitHub returned status ${response.statusCode}');
        return null;
      }

      final data = json.decode(response.body) as Map<String, dynamic>;
      final rawTag = data['tag_name'] as String? ?? '';
      final latestVersion = rawTag.replaceAll(RegExp(r'^[vV]'), '').trim();
      final releaseTitle = data['name'] as String? ?? 'New Version Available';
      final releaseNotes = data['body'] as String? ?? '';

      final assets = (data['assets'] as List<dynamic>?) ?? [];

      // Find best matching APK (prefer arm64, then any .apk)
      Map<String, dynamic>? selectedAsset;
      for (final a in assets) {
        if (a is Map<String, dynamic>) {
          final name = (a['name'] as String? ?? '').toLowerCase();
          if (name.endsWith('.apk') &&
              (name.contains('arm64') || name.contains('arm64-v8a'))) {
            selectedAsset = a;
            break;
          }
        }
      }
      if (selectedAsset == null) {
        for (final a in assets) {
          if (a is Map<String, dynamic>) {
            final name = (a['name'] as String? ?? '').toLowerCase();
            if (name.endsWith('.apk')) {
              selectedAsset = a;
              break;
            }
          }
        }
      }

      final downloadUrl =
          selectedAsset?['browser_download_url'] as String? ?? '';
      final apkSize = (selectedAsset?['size'] as num?)?.toInt() ?? 0;
      final hasUpdate = _isNewerVersion(latestVersion, currentVersion);

      return UpdateInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        releaseTitle: releaseTitle,
        releaseNotes: releaseNotes,
        downloadUrl: downloadUrl,
        apkSize: apkSize,
        hasUpdate: hasUpdate,
      );
    } catch (e) {
      debugPrint('UpdateService.checkForUpdate error: $e');
      return null;
    }
  }

  static Stream<UpdateProgress> executeDownloadAndInstall(
    String downloadUrl, {
    int expectedBytes = 0,
  }) async* {
    if (kIsWeb || !Platform.isAndroid) {
      yield const UpdateProgress(
        status: UpdateProgressStatus.error,
        message: 'In-app update is only supported on Android devices.',
      );
      return;
    }

    try {
      yield const UpdateProgress(
        status: UpdateProgressStatus.downloading,
        progressPercent: 0,
      );

      final tempDir = await getTemporaryDirectory();
      final apkFile = File('${tempDir.path}/SongSaver_Update.apk');
      if (await apkFile.exists()) {
        try {
          await apkFile.delete();
        } catch (_) {}
      }

      final request = http.Request('GET', Uri.parse(downloadUrl));
      final client = http.Client();
      final response = await client.send(request);

      if (response.statusCode != 200) {
        yield UpdateProgress(
          status: UpdateProgressStatus.error,
          message: 'Server returned HTTP ${response.statusCode}',
        );
        return;
      }

      final totalBytes = response.contentLength ?? expectedBytes;
      int downloadedBytes = 0;
      final sink = apkFile.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (totalBytes > 0) {
          final pct =
              ((downloadedBytes / totalBytes) * 100).toInt().clamp(0, 100);
          yield UpdateProgress(
            status: UpdateProgressStatus.downloading,
            progressPercent: pct,
          );
        }
      }

      await sink.flush();
      await sink.close();
      client.close();

      yield const UpdateProgress(
        status: UpdateProgressStatus.installing,
        progressPercent: 100,
      );

      await OpenFilex.open(
        apkFile.path,
        type: 'application/vnd.android.package-archive',
      );
    } catch (e) {
      yield UpdateProgress(
        status: UpdateProgressStatus.error,
        message: 'Update failed: $e',
      );
    }
  }

  static bool _isNewerVersion(String latest, String current) {
    if (latest.isEmpty || current.isEmpty) return false;

    final cleanLatest = latest.replaceAll(RegExp(r'^[vV]'), '').trim();
    final cleanCurrent = current.replaceAll(RegExp(r'^[vV]'), '').trim();

    final latestBase = cleanLatest.split('+').first;
    final currentBase = cleanCurrent.split('+').first;

    final latestParts =
        latestBase.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final currentParts =
        currentBase.split('.').map((e) => int.tryParse(e) ?? 0).toList();

    while (latestParts.length < 3) {
      latestParts.add(0);
    }
    while (currentParts.length < 3) {
      currentParts.add(0);
    }

    for (int i = 0; i < 3; i++) {
      if (latestParts[i] > currentParts[i]) return true;
      if (latestParts[i] < currentParts[i]) return false;
    }

    final latestBuild = cleanLatest.contains('+')
        ? int.tryParse(cleanLatest.split('+')[1]) ?? 0
        : 0;
    final currentBuild = cleanCurrent.contains('+')
        ? int.tryParse(cleanCurrent.split('+')[1]) ?? 0
        : 0;

    return latestBuild > currentBuild;
  }
}