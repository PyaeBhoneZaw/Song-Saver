import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_settings.dart';
import '../services/download_manager.dart';
import '../services/native_engine.dart';
import '../services/resolver.dart';
import '../theme/app_theme.dart';
import '../widgets/premium.dart';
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
      final result = await _resolver.resolve(
        _urlController.text,
        widget.settings,
      );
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
        builder: (_) =>
            SettingsScreen(settings: widget.settings, native: widget.native),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const AppBackground(),
          SafeArea(
            bottom: false,
            child: AnimatedBuilder(
              animation: manager,
              builder: (context, _) {
                final showHelp = _result == null && manager.tasks.isEmpty;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    _buildHeader(context),
                    const SizedBox(height: 26),
                    _buildUrlCard(context),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      _ErrorCard(message: _error!),
                    ],
                    if (_result != null) ...[
                      const SizedBox(height: 28),
                      ..._buildResult(context),
                    ],
                    if (manager.tasks.isNotEmpty) ...[
                      const SizedBox(height: 28),
                      ..._buildQueue(context),
                    ],
                    if (showHelp) ...[
                      const SizedBox(height: 28),
                      const _HelpCard(),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const AppLogo(size: 48, radius: 15),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'SongSaver',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 22,
                  letterSpacing: -0.7,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                'Music to MP3 · on device',
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 12.5),
              ),
            ],
          ),
        ),
        GlassIconButton(
          icon: Icons.tune_rounded,
          tooltip: 'Settings',
          badge: !widget.settings.isConfigured,
          onPressed: _openSettings,
        ),
      ],
    );
  }

  Widget _buildUrlCard(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return GlassCard(
      highlighted: true,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.18 : 0.10,
              ),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  'NEW DOWNLOAD',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontSize: 10,
                    letterSpacing: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Turn any link\ninto music.',
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 31,
              height: 1.08,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Paste a song, playlist or audio link. We fetch the tracks and '
            'save them to your phone as MP3.',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _urlController,
            minLines: 1,
            maxLines: 3,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            enableSuggestions: false,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
            ),
            onSubmitted: (_) => _busy ? null : _resolve(),
            decoration: InputDecoration(
              hintText: 'Paste a song or playlist link',
              prefixIcon: Icon(Icons.link_rounded, color: scheme.primary),
              suffixIcon: IconButton(
                tooltip: 'Paste from clipboard',
                onPressed: _busy ? null : _paste,
                icon: const Icon(Icons.content_paste_rounded, size: 20),
              ),
            ),
          ),
          const SizedBox(height: 16),
          GradientButton(
            label: _busy ? 'Fetching tracks…' : 'Fetch tracks',
            icon: Icons.auto_awesome_rounded,
            busy: _busy,
            onPressed: _busy ? null : _resolve,
          ),
        ],
      ),
    );
  }

  List<Widget> _buildResult(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result!;
    final tracks = result.tracks;
    final allSelected = _selected.length == tracks.length;

    return [
      SectionHeader(
        eyebrow: result.isPlaylist ? 'Playlist' : 'Track',
        title: result.title,
        trailing: TextButton(
          onPressed: () => setState(() {
            if (allSelected) {
              _selected.clear();
            } else {
              _selected.addAll(tracks.map((track) => track.id));
            }
          }),
          child: Text(allSelected ? 'Clear' : 'Select all'),
        ),
      ),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
      const SizedBox(height: 16),
      GradientButton(
        label: _selected.isEmpty
            ? 'Select tracks to download'
            : _selected.length == 1
            ? 'Download 1 track'
            : 'Download ${_selected.length} tracks',
        icon: Icons.download_rounded,
        onPressed: _selected.isEmpty ? null : _downloadSelected,
      ),
      const SizedBox(height: 10),
      Text(
        'Saved to the Download folder on your device.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
      ),
    ];
  }

  List<Widget> _buildQueue(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final manager = widget.manager;
    final tasks = manager.tasks;
    final finished = tasks.where((task) => task.isFinished).length;

    return [
      SectionHeader(
        eyebrow: 'Queue',
        title: 'Downloads',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '${tasks.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            if (finished > 0)
              TextButton(
                onPressed: manager.clearFinished,
                child: const Text('Clear'),
              ),
          ],
        ),
      ),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
    ];
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: scheme.error.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.priority_high_rounded,
              size: 18,
              color: scheme.error,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onErrorContainer,
                height: 1.45,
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
      'Tap Fetch tracks to see what is behind it. Spotify track and playlist '
          'links are matched to YouTube audio.',
      'Pick the tracks and tap Download — they are saved as MP3 on your phone.',
    ];

    return GlassCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: Brand.primaryGradient,
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: [
                    BoxShadow(
                      color: Brand.primary.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'How it works',
                style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 20),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 23,
                    height: 23,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontSize: 11,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      steps[i],
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            'Only download music you have the rights to.',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
