import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User settings, persisted with SharedPreferences.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs, this._resolverUrl, this._apiToken);

  static const String _resolverUrlKey = 'resolver_url';
  static const String _apiTokenKey = 'api_token';

  final SharedPreferences _prefs;
  String _resolverUrl;
  String _apiToken;

  static Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings._(
      prefs,
      prefs.getString(_resolverUrlKey) ?? '',
      prefs.getString(_apiTokenKey) ?? '',
    );
  }

  /// Raw value as typed by the user.
  String get resolverUrl => _resolverUrl;

  String get apiToken => _apiToken;

  bool get isConfigured => baseUrl.isNotEmpty;

  /// Resolver address with a scheme and no trailing slash, e.g.
  /// `http://192.168.1.20:8000`.
  String get baseUrl => normalizeServerUrl(_resolverUrl);

  Map<String, String> get headers {
    final token = _apiToken.trim();
    return token.isEmpty ? const <String, String>{} : {'X-API-Token': token};
  }

  static String normalizeServerUrl(String input) {
    var url = input.trim();
    if (url.isEmpty) return '';
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Future<void> update({
    required String resolverUrl,
    required String apiToken,
  }) async {
    _resolverUrl = resolverUrl.trim();
    _apiToken = apiToken.trim();
    await _prefs.setString(_resolverUrlKey, _resolverUrl);
    await _prefs.setString(_apiTokenKey, _apiToken);
    notifyListeners();
  }
}
