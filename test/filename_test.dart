import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_downloader/models/track.dart';
import 'package:mp3_downloader/utils/filename.dart';

void main() {
  group('sanitizeFileName', () {
    test('replaces characters that file systems reject', () {
      expect(
        sanitizeFileName('AC/DC: Back in Black?'),
        'AC_DC_ Back in Black_',
      );
    });

    test('collapses whitespace and trims edges', () {
      expect(sanitizeFileName('  Hello    World.  '), 'Hello World');
    });

    test('falls back when nothing is left', () {
      expect(sanitizeFileName('   '), 'track');
      expect(sanitizeFileName('...'), 'track');
    });

    test('limits the length', () {
      expect(sanitizeFileName('a' * 300).length, 120);
    });
  });

  group('suggestedFileName', () {
    test('joins artist and title', () {
      const track = Track(
        id: '1',
        title: 'Song',
        artist: 'Artist',
        downloadUrl: 'https://example.com/song.mp3',
      );
      expect(suggestedFileName(track), 'Artist - Song');
    });

    test('uses the title alone when the artist is unknown', () {
      const track = Track(
        id: '1',
        title: 'Song',
        downloadUrl: 'https://example.com/song.mp3',
      );
      expect(suggestedFileName(track), 'Song');
    });
  });

  group('Track', () {
    test('reads duration and thumbnail from resolver JSON', () {
      final track = Track.fromJson({
        'id': 'abc',
        'title': 'T',
        'artist': 'A',
        'duration': 213.4,
        'thumbnail': 'https://example.com/cover.jpg',
        'download_url': 'https://example.com/audio',
      });

      expect(track.duration?.inSeconds, 213);
      expect(track.durationText, '3:33');
      expect(track.thumbnail, 'https://example.com/cover.jpg');
      expect(track.displayTitle, 'T');
    });

    test('treats a blank thumbnail as missing', () {
      final track = Track.fromJson({
        'title': 'T',
        'download_url': 'https://example.com/audio',
        'thumbnail': '   ',
      });
      expect(track.thumbnail, isNull);
    });
  });
}
