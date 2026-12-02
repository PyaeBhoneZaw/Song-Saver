"""SongSaver resolver.

Turns a song or playlist page link into downloadable audio files. The phone
talks to this small service instead of trying to extract audio itself.

    pip install -r requirements.txt
    uvicorn app:app --host 0.0.0.0 --port 8000

Endpoints
    GET  /health            capabilities of this instance
    POST /resolve           {"url": "..."} -> tracks with download URLs
    GET  /audio?url=...     the audio bytes for one page URL
"""

from __future__ import annotations

import os
import re
import shutil
import tempfile
from pathlib import Path
from typing import Any, Iterable, Optional
from urllib.parse import quote, urlparse

import yt_dlp
from fastapi import FastAPI, Header, HTTPException, Query, Request
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import BaseModel
from starlette.background import BackgroundTask

API_TOKEN = os.environ.get("API_TOKEN", "").strip()
TRANSCODE_MP3 = os.environ.get("TRANSCODE_MP3", "1").strip().lower() not in {
    "0",
    "false",
    "no",
}
FFMPEG = shutil.which("ffmpeg")

try:
    MAX_TRACKS = max(1, int(os.environ.get("MAX_TRACKS", "100")))
except ValueError:
    MAX_TRACKS = 100

AUDIO_EXTENSIONS = {
    ".mp3",
    ".m4a",
    ".aac",
    ".ogg",
    ".oga",
    ".opus",
    ".wav",
    ".flac",
    ".weba",
}

MEDIA_TYPES = {
    ".mp3": "audio/mpeg",
    ".m4a": "audio/mp4",
    ".webm": "audio/webm",
    ".opus": "audio/ogg",
    ".ogg": "audio/ogg",
    ".oga": "audio/ogg",
    ".aac": "audio/aac",
    ".flac": "audio/flac",
    ".wav": "audio/wav",
}

DRM_HOSTS = (
    "spotify.com",
    "music.apple.com",
    "deezer.com",
    "tidal.com",
    "music.amazon.com",
)

DRM_MESSAGE = (
    "Spotify, Apple Music, Deezer and Tidal links are DRM protected and cannot "
    "be converted. Paste a YouTube, SoundCloud, Bandcamp or direct audio link instead."
)

YDL_OPTIONS: dict[str, Any] = {
    "quiet": True,
    "no_warnings": True,
    "nocheckcertificate": True,
    "socket_timeout": 20,
    "retries": 2,
}

app = FastAPI(title="SongSaver resolver", version="1.0.0")


class ResolveRequest(BaseModel):
    url: str


def _require_token(token: Optional[str]) -> None:
    if API_TOKEN and token != API_TOKEN:
        raise HTTPException(status_code=401, detail="Invalid or missing X-API-Token.")


def _reject_drm(url: str) -> None:
    host = urlparse(url).netloc.lower().split(":")[0]
    if any(host == drm or host.endswith("." + drm) for drm in DRM_HOSTS):
        raise HTTPException(status_code=400, detail=DRM_MESSAGE)


def _normalize_url(raw: str) -> str:
    url = (raw or "").strip()
    if not url:
        raise HTTPException(status_code=400, detail="The url field is required.")
    if not re.match(r"^https?://", url, re.IGNORECASE):
        url = "https://" + url
    if not urlparse(url).netloc:
        raise HTTPException(status_code=400, detail="That is not a valid link.")
    return url


def _is_direct_audio(url: str) -> bool:
    return Path(urlparse(url).path).suffix.lower() in AUDIO_EXTENSIONS


def _base_url(request: Request) -> str:
    return str(request.base_url).rstrip("/")


def _clean(value: Any) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()


def _split_title_artist(title: Any, artist: Any) -> tuple[str, str]:
    clean_title = _clean(title)
    clean_artist = _clean(artist)

    if not clean_artist and " - " in clean_title:
        possible_artist, possible_title = clean_title.split(" - ", 1)
        if 0 < len(possible_artist) <= 60 and possible_title.strip():
            clean_artist, clean_title = possible_artist, possible_title.strip()

    if clean_artist.lower().endswith(" - topic"):
        clean_artist = clean_artist[: -len(" - topic")].strip()

    return clean_title or "Untitled", clean_artist


def _thumbnail(info: dict[str, Any]) -> Optional[str]:
    thumbnails = info.get("thumbnails") or []
    if thumbnails:
        last = thumbnails[-1]
        if isinstance(last, dict) and last.get("url"):
            return str(last["url"])
    value = info.get("thumbnail")
    return str(value) if value else None


def _page_url(info: dict[str, Any]) -> Optional[str]:
    for key in ("webpage_url", "original_url", "url"):
        value = info.get(key)
        if isinstance(value, str) and value.startswith("http"):
            return value

    extractor = str(info.get("ie_key") or info.get("extractor_key") or "")
    if extractor.lower().startswith("youtube") and info.get("id"):
        return f"https://www.youtube.com/watch?v={info['id']}"
    return None


def _make_track(
    track_id: str,
    title: str,
    artist: str,
    duration: Optional[int],
    page_url: str,
    download_url: str,
    thumbnail: Optional[str],
) -> dict[str, Any]:
    return {
        "id": track_id,
        "title": title,
        "artist": artist,
        "duration": duration,
        "thumbnail": thumbnail,
        "page_url": page_url,
        "download_url": download_url,
    }


def _entry_to_track(info: Optional[dict[str, Any]], base: str) -> Optional[dict[str, Any]]:
    if not info:
        return None
    page_url = _page_url(info)
    if not page_url:
        return None

    title, artist = _split_title_artist(
        info.get("title") or info.get("id"),
        info.get("artist")
        or info.get("creator")
        or info.get("uploader")
        or info.get("channel"),
    )

    duration = info.get("duration")
    if not isinstance(duration, (int, float)) or duration <= 0:
        duration = None
    else:
        duration = int(duration)

    return _make_track(
        track_id=str(info.get("id") or page_url),
        title=title,
        artist=artist,
        duration=duration,
        page_url=page_url,
        download_url=f"{base}/audio?url={quote(page_url, safe='')}",
        thumbnail=_thumbnail(info),
    )


def _humanize(error: Exception) -> str:
    message = re.sub(r"\x1b\[[0-9;]*m", "", str(error)).strip()
    message = re.sub(r"^ERROR:\s*", "", message, flags=re.IGNORECASE)
    return message[:400] or "The link could not be processed."


def _safe_filename(value: str) -> str:
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", value or "")
    name = re.sub(r"\s+", " ", name).strip(" .")
    return (name or "track")[:120]


def _audio_files(directory: str) -> Iterable[Path]:
    for path in Path(directory).iterdir():
        if path.is_file() and path.suffix.lower() in MEDIA_TYPES:
            yield path


@app.get("/health")
def health(x_api_token: Optional[str] = Header(default=None)) -> dict[str, Any]:
    _require_token(x_api_token)
    return {
        "ok": True,
        "yt_dlp": yt_dlp.version.__version__,
        "ffmpeg": bool(FFMPEG),
        "transcode_mp3": bool(TRANSCODE_MP3 and FFMPEG),
        "auth_required": bool(API_TOKEN),
        "max_tracks": MAX_TRACKS,
    }


@app.post("/resolve")
def resolve(
    payload: ResolveRequest,
    request: Request,
    x_api_token: Optional[str] = Header(default=None),
) -> dict[str, Any]:
    _require_token(x_api_token)
    url = _normalize_url(payload.url)
    _reject_drm(url)
    base = _base_url(request)

    if _is_direct_audio(url):
        name = Path(urlparse(url).path).stem or "audio"
        title, artist = _split_title_artist(name, "")
        return {
            "kind": "track",
            "title": title,
            "tracks": [_make_track("direct", title, artist, None, url, url, None)],
        }

    try:
        with yt_dlp.YoutubeDL({**YDL_OPTIONS, "extract_flat": "in_playlist"}) as ydl:
            info = ydl.extract_info(url, download=False)
    except yt_dlp.utils.DownloadError as error:
        raise HTTPException(status_code=400, detail=_humanize(error)) from error
    except Exception as error:  # noqa: BLE001 - surface any extractor failure
        raise HTTPException(status_code=400, detail=_humanize(error)) from error

    if not info:
        raise HTTPException(status_code=400, detail="Nothing was found behind that link.")

    entries = info.get("entries")
    if entries:
        tracks: list[dict[str, Any]] = []
        for index, entry in enumerate(entries):
            if index >= MAX_TRACKS:
                break
            track = _entry_to_track(entry, base)
            if track:
                tracks.append(track)

        if not tracks:
            raise HTTPException(
                status_code=400,
                detail="That playlist has no playable tracks.",
            )

        return {
            "kind": "playlist" if len(tracks) > 1 else "track",
            "title": _clean(info.get("title")) or f"{len(tracks)} tracks",
            "tracks": tracks,
        }

    track = _entry_to_track(info, base)
    if not track:
        raise HTTPException(
            status_code=400,
            detail="No audio stream was found for that link.",
        )
    return {"kind": "track", "title": track["title"], "tracks": [track]}


@app.get("/audio", response_model=None)
def audio(
    url: str = Query(..., description="Page URL of the song to download"),
    x_api_token: Optional[str] = Header(default=None),
) -> FileResponse | RedirectResponse:
    _require_token(x_api_token)
    url = _normalize_url(url)
    _reject_drm(url)

    if _is_direct_audio(url):
        return RedirectResponse(url, status_code=307)

    tmpdir = tempfile.mkdtemp(prefix="songsaver-")
    options: dict[str, Any] = {
        **YDL_OPTIONS,
        "noplaylist": True,
        "format": "bestaudio/best",
        "outtmpl": os.path.join(tmpdir, "%(title).100B.%(ext)s"),
        "restrictfilenames": True,
    }
    if TRANSCODE_MP3 and FFMPEG:
        options["postprocessors"] = [
            {
                "key": "FFmpegExtractAudio",
                "preferredcodec": "mp3",
                "preferredquality": "192",
            }
        ]

    try:
        with yt_dlp.YoutubeDL(options) as ydl:
            info = ydl.extract_info(url, download=True) or {}
    except yt_dlp.utils.DownloadError as error:
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise HTTPException(status_code=400, detail=_humanize(error)) from error
    except Exception as error:  # noqa: BLE001 - surface any download failure
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise HTTPException(status_code=400, detail=_humanize(error)) from error

    files = sorted(_audio_files(tmpdir), key=lambda path: path.stat().st_size, reverse=True)
    if not files:
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise HTTPException(
            status_code=500,
            detail="The server could not produce an audio file. Is ffmpeg installed?",
        )

    media = files[0]
    title, artist = _split_title_artist(
        info.get("title") or media.stem,
        info.get("artist") or info.get("creator") or info.get("uploader"),
    )
    filename = _safe_filename(f"{artist} - {title}" if artist else title)
    suffix = media.suffix.lower()

    return FileResponse(
        media,
        media_type=MEDIA_TYPES.get(suffix, "application/octet-stream"),
        filename=f"{filename}{suffix}",
        background=BackgroundTask(shutil.rmtree, tmpdir, True),
    )


if __name__ == "__main__":
    import uvicorn

    uvicorn.run("app:app", host="0.0.0.0", port=int(os.environ.get("PORT", "8000")))
