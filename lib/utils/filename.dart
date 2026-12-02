import '../models/track.dart';

final RegExp _illegalCharacters = RegExp(r'[<>:"/\\|?*\x00-\x1F]');
final RegExp _repeatedWhitespace = RegExp(r'\s+');
final RegExp _edgeDotsAndSpaces = RegExp(r'^[.\s]+|[.\s]+$');

/// Removes characters that are not allowed in file names on Android or iOS.
String sanitizeFileName(String input, {int maxLength = 120}) {
  var name = input
      .replaceAll(_illegalCharacters, '_')
      .replaceAll(_repeatedWhitespace, ' ')
      .trim();
  name = name.replaceAll(_edgeDotsAndSpaces, '');
  if (name.length > maxLength) {
    name = name.substring(0, maxLength).trim();
  }
  return name.isEmpty ? 'track' : name;
}

/// "Artist - Title", or just the title when the artist is unknown.
String suggestedFileName(Track track) {
  final artist = track.displayArtist;
  if (artist.isEmpty) return sanitizeFileName(track.displayTitle);
  return sanitizeFileName('$artist - ${track.displayTitle}');
}
