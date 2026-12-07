# SongSaver

Paste a link to a song or playlist, pick the tracks, and download them to your
phone as MP3 files.

## What it does

1. **Paste** a link (clipboard button included).
2. **Fetch tracks** – the app resolves the link into a track list.
3. **Download** – selected tracks are fetched one or two at a time with live
   progress, saved as `Artist - Title.mp3`.

Files land in `Download/SongSaver/` on Android and in the app's Documents folder
(visible in the iOS Files app) — the app falls back to its private folder when
storage permission is refused.

## How links are resolved

| Link type | What happens |
| --- | --- |
| Direct audio file (`.mp3`, `.m4a`, `.flac`, `.ogg`, `.wav`) | Downloaded on the phone. No server needed. |
| YouTube / SoundCloud / Bandcamp / other page links (Android) | Converted on the phone by the bundled yt-dlp + ffmpeg engine. |
| The same page links on iOS, or if the engine fails | Sent to the optional resolver server, which extracts and converts the audio with `yt-dlp`. |
| Spotify track or playlist (Android) | Spotify's public metadata gives the artist and title; the app searches YouTube for the same song and downloads the matching audio. Spotify's DRM audio itself is never downloaded. Playlists need a free Spotify Client ID/Secret in **Settings → Spotify** (or work through Spotify's public embed page when it is available). |
| Apple Music, Deezer, Tidal, Amazon Music | Rejected: those services are DRM protected. |

### On-device engine (Android)

The Android build bundles [`youtubedl-android`](https://github.com/yausername/youtubedl-android)
(yt-dlp + ffmpeg), so page links work without any server. The first link
initialises Python and ffmpeg from the APK, which takes a few seconds; after
that the engine runs locally. **Settings → Update yt-dlp** fetches a newer
extractor when a site changes.

Trade-offs: the library adds roughly 125 MB to the universal APK (a per-ABI
build is considerably smaller), is GPL-3.0 (so a published build must comply
with the GPL), and is Android-only — iOS cannot spawn the subprocesses it
needs.

The resolver server remains available as a fallback and for iOS. It lives in
[`server/`](server/README.md); start it and put its address in **Settings**.

## Run the app

```bash
flutter pub get
flutter run
```

Build an installable APK:

```bash
flutter build apk --release
```

Because the bundled engine ships native libraries for every ABI, the universal
APK is large. `flutter build apk --release --split-per-abi` produces much
smaller per-device APKs (pick `app-arm64-v8a-release.apk` for modern phones).

## Project layout

```
lib/
  main.dart                 app entry + theme
  models/track.dart         a single song
  screens/home_screen.dart  paste → fetch → select → download
  screens/settings_screen.dart  resolver address and connection test
  services/resolver.dart    link → tracks (Spotify matching, direct links, engine/server)
  services/spotify_link.dart  parses Spotify track and playlist URLs
  services/download_manager.dart  queue, progress, storage, retry
  services/native_engine.dart     Dart side of the Android yt-dlp channel
  services/app_settings.dart      persisted settings
  utils/filename.dart       safe "Artist - Title" file names
  widgets/                  track row and queue row
server/                     yt-dlp resolver service (FastAPI)
```

## Android storage permission

On Android 10+ writing into the public `Download` folder requires
*All files access* (`MANAGE_EXTERNAL_STORAGE`). The app asks for it on the first
download; without it, songs are saved to the app's own folder instead. Google
Play restricts this permission, so for a Play Store release you would switch to
MediaStore or the Storage Access Framework.

## Limitations

- Only audio the resolver/yt-dlp can access is downloadable; logins, paid tiers
  and DRM are out of scope.
- Spotify track links are matched to a YouTube search result. That match is
  usually the official upload, but it is a different file from Spotify's.
- Playlists (including Spotify playlists) are capped at 100 entries by default
  (`MAX_TRACKS` on the server).
- MP3 output needs `ffmpeg` on the resolver machine; without it the original
  m4a/webm is delivered.
- Downloads are foreground only — there is no background service or notification
  yet, so keep the app open while a batch runs.
- The on-device engine is Android-only; iOS needs the resolver server.
- yt-dlp needs occasional updates when sites change — use **Settings → Update
  yt-dlp**.

Only download music you have the rights to, and respect each site's terms of
service.
