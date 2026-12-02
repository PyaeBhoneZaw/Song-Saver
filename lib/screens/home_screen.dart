import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_settings.dart';
import '../services/download_manager.dart';
import '../services/native_engine.dart';
import '../services/resolver.dart';
import '../widgets/queue_tile.dart';
import '../widgets/track_tile.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.settings,
    required this.manager,
    required this.native,
  });

  final AppSettings settings;
  final DownloadManager manager;
  final NativeEngine native;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _urlController = TextEditingController();
  late final Resolver _resolver = Resolver(native: widget.native);
  final Set<String> _selected = <String>{};

  ResolveResult? _result;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      _showMessage('Your clipboard is empty.');
      return;
    }
    setState(() {
      _urlController.text = text;
      _urlController.selection = TextSelection.collapsed(offset: text.length);
    });
  }

  Future<void> _resolve() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await _resolver.resolve(_urlController.text, widget.settings);
      if (!mounted) return;
      setState(() {
        _result = result;
        _selected
          ..clear()
          ..addAll(result.tracks.map((track) => track.id));
      });
    } on ResolveFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _error = failure.message;
        _result = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Something went wrong while reading that link: $error';
        _result = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _downloadSelected() {
    final result = _result;
    if (result == null) return;
    final tracks = result.tracks
        .where((track) => _selected.contains(track.id))
        .toList(growable: false);
    if (tracks.isEmpty) return;

    final before = widget.manager.tasks.length;
    widget.manager.enqueueAll(tracks);
    final added = widget.manager.tasks.length - before;

    if (added == 0) {
      _showMessage('Those tracks are already in the queue.');
    } else {
      _showMessage(
        added == 1
            ? 'Added 1 track to the queue.'
            : 'Added $added tracks to the queue.',
      );
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          settings: widget.settings,
          native: widget.native,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Text(
          'SongSaver',
          style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        actions: [
          IconButton(
            tooltip: 'Settings',
            onPressed: _openSettings,
            icon: Badge(
              isLabelVisible: !widget.settings.isConfigured,
              smallSize: 8,
              child: const Icon(Icons.settings_outlined),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: AnimatedBuilder(
        animation: manager,
        builder: (context, _) {
          final showHelp = _result == null && manager.tasks.isEmpty;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              _buildUrlCard(context),
              if (_error != null) ...[
                const SizedBox(height: 12),
                _ErrorCard(message: _error!),
              ],
              if (_result != null) ...[
                const SizedBox(height: 20),
                ..._buildResult(context),
              ],
              if (manager.tasks.isNotEmpty) ...[
                const SizedBox(height: 20),
                ..._buildQueue(context),
              ],
              if (showHelp) ...[
                const SizedBox(height: 24),
                const _HelpCard(),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildUrlCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Paste a song or playlist link', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'We will fetch the tracks and save them to your phone as MP3.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _urlController,
              minLines: 1,
              maxLines: 3,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _busy ? null : _resolve(),
              decoration: InputDecoration(
                hintText: 'https://…',
                prefixIcon: const Icon(Icons.link_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Paste from clipboard',
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _resolve,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.travel_explore_rounded),
                label: Text(_busy ? 'Fetching…' : 'Fetch tracks'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildResult(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result!;
    final tracks = result.tracks;
    final allSelected = _selected.length == tracks.length;

    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.isPlaylist ? 'PLAYLIST' : 'TRACK',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  result.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              if (allSelected) {
                _selected.clear();
              } else {
                _selected.addAll(tracks.map((track) => track.id));
              }
            }),
            child: Text(allSelected ? 'Clear' : 'Select all'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < tracks.length; i++)
              TrackTile(
                track: tracks[i],
                selected: _selected.contains(tracks[i].id),
                onChanged: (selected) => setState(() {
                  if (selected) {
                    _selected.add(tracks[i].id);
                  } else {
                    _selected.remove(tracks[i].id);
                  }
                }),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _selected.isEmpty ? null : _downloadSelected,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          icon: const Icon(Icons.download_rounded),
          label: Text(
            _selected.isEmpty
                ? 'Select tracks to download'
                : _selected.length == 1
                    ? 'Download 1 track'
                    : 'Download ${_selected.length} tracks',
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildQueue(BuildContext context) {
    final theme = Theme.of(context);
    final manager = widget.manager;
    final tasks = manager.tasks;
    final finished = tasks.where((task) => task.isFinished).length;

    return [
      Row(
        children: [
          Text('Downloads', style: theme.textTheme.titleMedium),
          const SizedBox(width: 8),
          Text(
            '${tasks.length}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          if (finished > 0)
            TextButton(
              onPressed: manager.clearFinished,
              child: const Text('Clear finished'),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < tasks.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                QueueTile(
                  task: tasks[i],
                  onCancel: () => manager.cancel(tasks[i].id),
                  onRetry: () => manager.retry(tasks[i].id),
                  onRemove: () => manager.remove(tasks[i].id),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 20,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const steps = [
      'Paste a link to a song, playlist or direct audio file.',
      'Tap Fetch tracks to see what is behind it.',
      'Pick the tracks and tap Download — they are saved as MP3 on your phone.',
    ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How it works', style: theme.textTheme.titleSmall),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      steps[i],
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'On Android, YouTube, SoundCloud, Bandcamp and other page links are '
            'converted on the phone itself — no server needed. On iOS, or if the '
            'on-device engine cannot run, add a resolver server in Settings '
            'instead (see server/README.md).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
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
