# SongSaver resolver

The phone app cannot turn a YouTube/SoundCloud/Bandcamp **page** link into audio by
itself. This tiny service does that with [yt-dlp](https://github.com/yt-dlp/yt-dlp)
and serves the resulting file to the app.

Direct `.mp3` (and `.m4a`, `.flac`, …) links do **not** need this server.

## Run it

```bash
cd server
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

Install ffmpeg so tracks come out as real MP3s (`yt-dlp` uses it to convert):

```bash
sudo apt install ffmpeg      # macOS: brew install ffmpeg
```

Start the server on your machine (same Wi-Fi as the phone):

```bash
uvicorn app:app --host 0.0.0.0 --port 8000
```

Then in the app: **Settings → Server address**:

| Where the app runs | Address to enter |
| --- | --- |
| Android emulator (server on this machine) | `http://10.0.2.2:8000` |
| Physical phone on the same Wi-Fi | `http://<your-computer-LAN-IP>:8000` |

Find the LAN IP with `hostname -I` (Linux/macOS) or `ipconfig` (Windows).

## Check it

```bash
curl http://localhost:8000/health
# {"ok":true,"yt_dlp":"2024.x","ffmpeg":true,"transcode_mp3":true,...}

curl -X POST http://localhost:8000/resolve \
  -H 'Content-Type: application/json' \
  -d '{"url":"https://soundcloud.com/artist/track"}'
```

## Options

| Environment variable | Default | Meaning |
| --- | --- | --- |
| `API_TOKEN` | *(empty)* | When set, every request must send `X-API-Token: <token>`. Enter the same value in the app. |
| `TRANSCODE_MP3` | `1` | Set to `0` to serve the original m4a/webm instead of converting to MP3. |
| `MAX_TRACKS` | `100` | Maximum playlist entries returned by `/resolve`. |
| `PORT` | `8000` | Port used by `python app.py`. |

## Endpoints

- `GET /health` – capabilities of this instance.
- `POST /resolve` – body `{"url": "..."}`, returns
  `{"kind": "track"|"playlist", "title": "...", "tracks": [{id, title, artist, duration, thumbnail, page_url, download_url}]}`.
- `GET /audio?url=<page-url>` – the audio bytes for one track, as an attachment.

## Notes

- Pages behind a login, paid content and DRM services (Spotify, Apple Music,
  Deezer, Tidal) are not supported.
- Conversion to MP3 happens one track at a time; a 3-minute song usually takes a
  few seconds on a laptop.
- Keep this service on your own network. If you expose it to the internet, set
  `API_TOKEN` and put it behind HTTPS.
