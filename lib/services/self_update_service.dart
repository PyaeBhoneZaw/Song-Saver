import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// A self-hosted updater for sideloaded APKs (no Google Play required).
///
/// The manifest should be a JSON file with at least:
/// ```json
/// { "version": "1.0.1", "url": "https://example.com/app-release.apk" }
/// ```
class SelfUpdateService {
  /// Checks for an update by fetching [manifestUrl].
  /// Returns `true` if a newer version is available and the download was started.
  static Future<bool> checkAndInstall({
    required String manifestUrl,
  }) async {
    final info = await PackageInfo.fromPlatform();
    final currentVersion = info.version;

    final response = await Dio().get(manifestUrl);
    final data = response.data as Map<String, dynamic>;
    final latestVersion = data['version'] as String;
    final downloadUrl = data['url'] as String;

    if (latestVersion == currentVersion) {
      return false;
    }

    final cacheDir = await getTemporaryDirectory();
    final savePath = '${cacheDir.path}/app-update-$latestVersion.apk';
    await Dio().download(downloadUrl, savePath);

    await OpenFilex.open(savePath);
    return true;
  }
}