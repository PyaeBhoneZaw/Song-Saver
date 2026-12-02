import 'package:flutter/material.dart';

import '../services/download_manager.dart';

class QueueTile extends StatelessWidget {
  const QueueTile({
    super.key,
    required this.task,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
  });

  final DownloadTask task;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = task.status == TaskStatus.failed;
    final subtitleColor = failed
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatusIcon(status: task.status),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.track.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  task.statusLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: subtitleColor,
                  ),
                ),
                if (task.status == TaskStatus.running) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: task.progress > 0 ? task.progress : null,
                      minHeight: 4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          _ActionButton(task: task, onCancel: onCancel, onRetry: onRetry, onRemove: onRemove),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.task,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
  });

  final DownloadTask task;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    switch (task.status) {
      case TaskStatus.queued:
      case TaskStatus.running:
        return IconButton(
          tooltip: 'Cancel',
          onPressed: onCancel,
          icon: const Icon(Icons.close_rounded),
        );
      case TaskStatus.failed:
      case TaskStatus.cancelled:
        return IconButton(
          tooltip: 'Retry',
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
        );
      case TaskStatus.done:
        return IconButton(
          tooltip: 'Remove from list',
          onPressed: onRemove,
          icon: const Icon(Icons.check_circle_rounded),
        );
    }
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final TaskStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (status) {
      case TaskStatus.done:
        return Icon(Icons.check_circle_rounded, color: scheme.primary);
      case TaskStatus.failed:
        return Icon(Icons.error_outline_rounded, color: scheme.error);
      case TaskStatus.cancelled:
        return Icon(Icons.remove_circle_outline_rounded, color: scheme.outline);
      case TaskStatus.running:
      case TaskStatus.queued:
        return Icon(Icons.downloading_rounded, color: scheme.secondary);
    }
  }
}
