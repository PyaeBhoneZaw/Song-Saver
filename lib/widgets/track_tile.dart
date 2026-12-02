import 'package:flutter/material.dart';

import '../models/track.dart';

class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.selected,
    required this.onChanged,
  });

  final Track track;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      if (track.displayArtist.isNotEmpty) track.displayArtist,
      if (track.durationText.isNotEmpty) track.durationText,
    ].join(' · ');

    return CheckboxListTile(
      value: selected,
      onChanged: (value) => onChanged(value ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.only(left: 4, right: 12),
      title: Text(
        track.displayTitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyLarge,
      ),
      subtitle: details.isEmpty
          ? null
          : Text(
              details,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      secondary: _Artwork(track: track),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = track.thumbnail;
    final placeholder = Container(
      width: 44,
      height: 44,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.music_note_rounded,
        size: 22,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: url == null
          ? placeholder
          : Image.network(
              url,
              width: 44,
              height: 44,
              fit: BoxFit.cover,
              cacheWidth: 132,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
