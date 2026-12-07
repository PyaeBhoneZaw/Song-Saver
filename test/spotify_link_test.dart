import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_downloader/services/spotify_link.dart';

void main() {
  group('parseSpotifyLink', () {
    test('reads a normal track link', () {
      final link = parseSpotifyLink(
        'https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC?si=abc123',
      );
      expect(link, isNotNull);
      expect(link!.id, '4uLU6hMCjMI75M1A2tKUQC');
      expect(link.isPlaylist, isFalse);
    });

    test('reads a playlist link with an intl segment', () {
      final link = parseSpotifyLink(
        'https://open.spotify.com/intl-de/playlist/37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(link, isNotNull);
      expect(link!.id, '37i9dQZF1DXcBWIGoYBM5M');
      expect(link.isPlaylist, isTrue);
    });

    test('reads embed and scheme-less links', () {
      expect(
        parseSpotifyLink('https://open.spotify.com/embed/track/abc123456789')
            ?.id,
        'abc123456789',
      );
      expect(
        parseSpotifyLink('open.spotify.com/track/zyx987654321')?.id,
        'zyx987654321',
      );
    });

    test('reads spotify: URIs', () {
      final track = parseSpotifyLink('spotify:track:4uLU6hMCjMI75M1A2tKUQC');
      expect(track?.id, '4uLU6hMCjMI75M1A2tKUQC');
      expect(track?.isPlaylist, isFalse);

      final playlist = parseSpotifyLink(
        'spotify:playlist:37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(playlist?.id, '37i9dQZF1DXcBWIGoYBM5M');
      expect(playlist?.isPlaylist, isTrue);
    });

    test('rejects albums, episodes and other services', () {
      expect(
        parseSpotifyLink(
          'https://open.spotify.com/album/4uLU6hMCjMI75M1A2tKUQC',
        ),
        isNull,
      );
      expect(
        parseSpotifyLink(
          'https://open.spotify.com/episode/4uLU6hMCjMI75M1A2tKUQC',
        ),
        isNull,
      );
      expect(
        parseSpotifyLink('https://youtube.com/watch?v=4uLU6hMCjMI75M1A2tKUQC'),
        isNull,
      );
    });

    test('rejects lookalike and short hosts', () {
      expect(
        parseSpotifyLink(
          'https://open.spotify.com.evil.test/track/abc123456789',
        ),
        isNull,
      );
      expect(parseSpotifyLink('https://spotify.link/abc'), isNull);
    });

    test('identifies short links separately', () {
      expect(isSpotifyShortHost('spotify.link'), isTrue);
      expect(isSpotifyShortHost('abc.spotify.link'), isTrue);
      expect(isSpotifyShortHost('open.spotify.com'), isFalse);
    });
  });
}
