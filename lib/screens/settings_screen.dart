import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/native_engine.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';


class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.native,
  });

  final AppSettings settings;
  final NativeEngine native;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController =
      TextEditingController(text: widget.settings.resolverUrl);
  late final TextEditingController _tokenController =
      TextEditingController(text: widget.settings.apiToken);

  bool _testing = false;
  String? _message;

  bool _engineBusy = false;
  late bool _engineReady = widget.native.isReady;
  bool _isCheckingUpdate = false;
  String? _engineMessage;

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  String get _engineStatus {
    if (_engineBusy) return 'Working…';
    if (!widget.native.isSupported) {
      return 'Only the Android app can run the engine.';
    }
    if (!_engineReady) return 'Not started yet — it starts on the first link.';
    final version = widget.native.version;
    return version == null || version.isEmpty
        ? 'Ready.'
        : 'Ready · yt-dlp $version';
  }

  Future<void> _checkEngine() async {
    setState(() {
      _engineBusy = true;
      _engineMessage = null;
    });
    final ready = await widget.native.initialize();
    if (!mounted) return;
    setState(() {
      _engineBusy = false;
      _engineReady = ready;
      _engineMessage = ready
          ? null
          : widget.native.isSupported
              ? 'Not available: ${widget.native.lastError ?? 'unknown error'}'
              : 'The on-device engine is bundled with the Android app only.';
    });
  }

  Future<void> _updateEngine() async {
    setState(() {
      _engineBusy = true;
      _engineMessage = 'Updating yt-dlp…';
    });
    final version = await widget.native.update();
    if (!mounted) return;
    setState(() {
      _engineBusy = false;
      _engineReady = widget.native.isReady;
      _engineMessage = version == null
          ? 'Update failed: ${widget.native.lastError ?? 'check your connection'}'
          : 'yt-dlp updated to $version.';
    });
  }

  Future<void> _testConnection() async {
    final base = AppSettings.normalizeServerUrl(_urlController.text);
    if (base.isEmpty) {
      setState(() => _message = 'Enter the server address first.');
      return;
    }

    setState(() {
      _testing = true;
      _message = null;
    });

    final token = _tokenController.text.trim();
    try {
      final response = await Dio().get<dynamic>(
        '$base/health',
        options: Options(
          headers: {if (token.isNotEmpty) 'X-API-Token': token},
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      final data = response.data;
      if (response.statusCode == 200 && data is Map) {
        final version = data['yt_dlp'] ?? 'unknown';
        final mp3 = data['ffmpeg'] == true
            ? 'MP3 conversion ready'
            : 'ffmpeg missing — files stay m4a/webm';
        setState(() => _message = 'Connected · yt-dlp $version · $mp3');
      } else if (response.statusCode == 401) {
        setState(() => _message = 'The API token was rejected.');
      } else {
        setState(
          () => _message = 'The server answered HTTP ${response.statusCode}.',
        );
      }
    } on DioException {
      if (!mounted) return;
      setState(() => _message = 'Could not reach $base.');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _handleCheckUpdate() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);

    try {
      final updateInfo = await UpdateService.checkForUpdate();
      if (!mounted) return;

      if (updateInfo != null && updateInfo.hasUpdate) {
        await UpdateDialog.show(context, updateInfo);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('SongSaver is up to date')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to check for updates: \$e')),
      );
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  Future<void> _save() async {
    final raw = _urlController.text.trim();
    final base = AppSettings.normalizeServerUrl(raw);
    final parsed = Uri.tryParse(base);
    if (base.isNotEmpty && (parsed == null || parsed.host.isEmpty)) {
      setState(() => _message = 'That server address is not valid.');
      return;
    }

    await widget.settings.update(
      resolverUrl: base,
      apiToken: _tokenController.text,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.memory_rounded,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'On-device engine',
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Converts YouTube, SoundCloud, Bandcamp and other page '
                    'links to MP3 on the phone itself. Bundled with the Android '
                    'app.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        _engineReady
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        size: 16,
                        color: _engineReady
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _engineStatus,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  if (_engineMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _engineMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _engineBusy ? null : _checkEngine,
                        child: const Text('Check engine'),
                      ),
                      OutlinedButton(
                        onPressed: _engineBusy ? null : _updateEngine,
                        child: const Text('Update yt-dlp'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // --- App updates section ---
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.system_update_rounded,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'App updates',
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _isCheckingUpdate
                            ? Icons.refresh_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: _isCheckingUpdate
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      Expanded(
                        child: Text(
                          _isCheckingUpdate
                              ? 'Checking…'
                              : 'Check for updates',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _isCheckingUpdate ? null : _handleCheckUpdate,
                    child: Text(_isCheckingUpdate ? 'Checking…' : 'Check'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Resolver server (optional)', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Used on iOS, or as a fallback when the on-device engine cannot '
            'handle a link. Start it from the server folder of this project and '
            'point the app at it.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Server address',
              hintText: 'http://192.168.1.20:8000',
              helperText: 'Leave empty if you only use the device or direct links.',
              prefixIcon: Icon(Icons.dns_outlined),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _tokenController,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'API token (optional)',
              helperText: 'Must match API_TOKEN on the server, when set.',
              prefixIcon: Icon(Icons.key_outlined),
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: _testing ? null : _testConnection,
            icon: _testing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering_rounded),
            label: Text(_testing ? 'Testing…' : 'Test connection'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 28),
          FilledButton(
            onPressed: _save,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text('Save'),
          ),
          const SizedBox(height: 16),
          Text(
            'Only download music you have the rights to.',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
