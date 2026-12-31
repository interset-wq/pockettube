"""yt-dlp downloader core: loopback HTTP API built on the standard library.

The exported Python API follows the droidpy service contract:
``start(data_dir, token) -> port``, ``stop()`` and ``version()``.
All ``/api/v1`` endpoints require ``Authorization: Bearer <token>``.
"""

from __future__ import annotations

import json
import re
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, urlparse

from droidpy_recovery import JobJournal

from .formats import extension_mime, summarize_info

VERSION = "0.1.0"
MAX_BODY_BYTES = 1024 * 1024
_ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")

_lock = threading.Lock()
_server: ThreadingHTTPServer | None = None
_thread: threading.Thread | None = None
_data_dir: Path | None = None
_downloads_dir: Path | None = None
_token = ""

_jobs: dict[str, dict] = {}
_jobs_lock = threading.Lock()
_journal: JobJournal | None = None
_journal_saved_at: dict[str, int] = {}
_files: dict[str, dict] = {}
_files_lock = threading.Lock()


class _UserError(Exception):
    """An error caused by user input or by the remote site."""


class _Cancelled(Exception):
    """Raised inside a progress hook to abort a download."""


class _NullLogger:
    def debug(self, message: str) -> None:
        pass

    def info(self, message: str) -> None:
        pass

    def warning(self, message: str) -> None:
        pass

    def error(self, message: str) -> None:
        pass


def _yt_dlp():
    import yt_dlp  # imported lazily so host unit tests do not need yt-dlp

    return yt_dlp


def _yt_dlp_version() -> str:
    try:
        return str(_yt_dlp().version.__version__)
    except Exception:
        return ""


def _clean_error(exc: BaseException) -> str:
    text = _ANSI_RE.sub("", str(exc)).strip()
    if text.startswith("ERROR: "):
        text = text[len("ERROR: "):]
    if len(text) > 600:
        text = text[:600].rstrip() + "..."
    return text or exc.__class__.__name__


def _cookie_file() -> Path | None:
    if _data_dir is None:
        return None
    return _data_dir / "cookies.txt"


def _cookies_path() -> Path | None:
    path = _cookie_file()
    if path is not None and path.is_file():
        return path
    return None


def _cookie_status() -> dict:
    path = _cookie_file()
    if path is None or not path.is_file():
        return {"present": False, "bytes": 0, "modified_at": 0}
    try:
        stat = path.stat()
    except OSError:
        return {"present": False, "bytes": 0, "modified_at": 0}
    return {
        "present": True,
        "bytes": stat.st_size,
        "modified_at": int(stat.st_mtime),
    }


def _remove_cookies() -> bool:
    path = _cookie_file()
    if path is None:
        return False
    try:
        existed = path.is_file()
        path.unlink(missing_ok=True)
    except OSError:
        return False
    return existed


def _host_call(method: str, *args: object) -> object | None:
    """Invoke the allowlisted PocketTube host callback when running in-app."""
    try:
        import droidpy_android as android

        if not android.has_host("pockettube"):
            return None
        return android.call_host("pockettube", method, *args)
    except Exception:
        return None


def _base_params() -> dict:
    params = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "noplaylist": True,
        "socket_timeout": 20,
        "retries": 2,
        "extractor_retries": 1,
        "fragment_retries": 3,
        # External JS runtimes (deno/node/bun/quickjs) need subprocesses, which
        # are unavailable on Android. Disable lookup so yt-dlp does not probe.
        "js_runtimes": {},
        "logger": _NullLogger(),
    }
    cookies = _cookies_path()
    if cookies is not None:
        params["cookiefile"] = str(cookies)
    return params


def _validate_url(value: object) -> str:
    if not isinstance(value, str):
        raise _UserError("url is required")
    url = value.strip()
    if not url:
        raise _UserError("url is required")
    if len(url) > 4096:
        raise _UserError("url is too long")
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise _UserError("url must start with http:// or https://")
    return url


def _extract_info(url: str) -> dict:
    """Extract metadata without downloading; raises _UserError on failure.

    The fully processed info dict is needed to classify formats reliably:
    extractors may leave ``format_id`` empty and rely on yt-dlp to assign ids
    while processing. Reusing this processed dict for the actual download is
    unsafe because it already carries the default ``requested_formats``
    selection, so ``_run_download`` extracts fresh with the chosen format.
    """
    yt_dlp = _yt_dlp()
    try:
        with yt_dlp.YoutubeDL(_base_params()) as ydl:
            info = ydl.extract_info(url, download=False)
    except Exception as exc:  # yt-dlp raises DownloadError and friends
        raise _UserError(_clean_error(exc)) from exc
    if not isinstance(info, dict):
        raise _UserError("the site returned no video information")
    if info.get("_type") in ("playlist", "multi_video"):
        entries = [entry for entry in (info.get("entries") or []) if isinstance(entry, dict)]
        if not entries:
            raise _UserError("no playable entry was found at this URL")
        info = entries[0]
    return info


def _summarize(url: str) -> dict:
    return summarize_info(_extract_info(url))


def _downloaded_filepath(downloaded: dict) -> Path | None:
    requested = downloaded.get("requested_downloads") or []
    filepath = None
    if requested and isinstance(requested[0], dict):
        filepath = requested[0].get("filepath") or requested[0].get("_filename")
    if not filepath:
        filepath = downloaded.get("filepath") or downloaded.get("_filename")
    return Path(filepath) if filepath else None


def _sanitize_filename_part(value: object, limit: int) -> str:
    text = re.sub(r'[\\/:*?"<>|\x00-\x1f]+', "_", str(value or "")).strip().strip(".")
    if not text:
        text = "video"
    return text[:limit].rstrip() or "video"


def _best_audio_entry(summary: dict) -> dict | None:
    audio_entries = [
        entry
        for entry in (summary.get("formats") or [])
        if isinstance(entry, dict) and entry.get("kind") == "audio"
    ]
    if not audio_entries:
        return None
    # MediaMuxer can put AAC into MP4; prefer m4a/AAC over Opus/WebM when both exist.
    for entry in audio_entries:
        ext = str(entry.get("ext") or "").lower()
        codec = str(entry.get("acodec") or "").lower()
        if ext in ("m4a", "mp4", "aac") or codec.startswith("mp4a"):
            return entry
    return audio_entries[0]


def _host_merge(video_path: Path, audio_path: Path, output_path: Path) -> None:
    try:
        import droidpy_android as android
    except Exception as exc:
        raise _UserError("merging video and audio is only available in the Android app") from exc
    try:
        if not android.has_host("pockettube"):
            raise _UserError("merging video and audio is only available in the Android app")
        result = android.call_host(
            "pockettube",
            "merge_media",
            str(video_path),
            str(audio_path),
            str(output_path),
        )
    except _UserError:
        raise
    except Exception as exc:
        raise _UserError(f"could not merge video and audio: {exc}") from exc
    if result is not True and str(result).lower() not in ("true", "1", "ok"):
        raise _UserError(f"could not merge video and audio: {result}")
    if not output_path.is_file() or output_path.stat().st_size <= 0:
        raise _UserError("could not merge video and audio: output file was not created")


def _download_single_stream(url: str, format_id: str, template: Path, progress_hook) -> tuple[dict, Path]:
    params = _base_params()
    params.update(
        {
            "format": format_id,
            "outtmpl": str(template),
            "progress_hooks": [progress_hook],
            "continuedl": True,
            "overwrites": False,
        }
    )
    with _yt_dlp().YoutubeDL(params) as ydl:
        downloaded = ydl.extract_info(url, download=True)
    if not isinstance(downloaded, dict):
        raise _UserError("yt-dlp returned no download information")
    path = _downloaded_filepath(downloaded)
    if path is None:
        raise _UserError("download finished but the output file was not reported")
    if not path.is_file():
        raise _UserError(f"downloaded file is missing: {path.name}")
    return downloaded, path


def _download_merged(
    job_id: str,
    url: str,
    summary: dict,
    video_entry: dict,
    audio_entry: dict,
) -> None:
    assert _downloads_dir is not None
    video_template = _downloads_dir / f".merge-{job_id}-video.%(ext)s"
    audio_template = _downloads_dir / f".merge-{job_id}-audio.%(ext)s"
    merged_path = _downloads_dir / f".merge-{job_id}-merged.mp4"
    video_path: Path | None = None
    audio_path: Path | None = None
    state = {"done_bytes": 0}
    video_size = int(video_entry.get("size_bytes") or 0)
    audio_size = int(audio_entry.get("size_bytes") or 0)
    expected_total = (video_size + audio_size) if video_size + audio_size > 0 else None

    def make_hook():
        def hook(data: dict) -> None:
            if _is_cancelled(job_id):
                raise _Cancelled()
            status = data.get("status")
            if status == "downloading":
                current = int(data.get("downloaded_bytes") or 0)
                combined = state["done_bytes"] + current
                fields: dict = {
                    "state": "downloading",
                    "downloaded_bytes": combined,
                    "progress": None,
                }
                if expected_total:
                    fields["progress"] = min(combined / float(expected_total), 0.999)
                    fields["total_bytes"] = int(expected_total)
                speed = data.get("speed")
                if isinstance(speed, (int, float)) and speed > 0:
                    fields["speed"] = speed
                    if expected_total:
                        remaining = expected_total - combined
                        if remaining > 0:
                            fields["eta"] = remaining / speed
                _update_job(job_id, **fields)
            elif status == "finished":
                final = data.get("total_bytes") or data.get("downloaded_bytes") or 0
                state["done_bytes"] += int(final)

        return hook

    try:
        _update_job(
            job_id,
            state="downloading",
            progress=0.0,
            downloaded_bytes=0,
            total_bytes=int(expected_total) if expected_total else None,
        )
        video_info, video_path = _download_single_stream(
            url, str(video_entry["format_id"]), video_template, make_hook()
        )
        if _is_cancelled(job_id):
            raise _Cancelled()
        _audio_info, audio_path = _download_single_stream(
            url, str(audio_entry["format_id"]), audio_template, make_hook()
        )
        if _is_cancelled(job_id):
            raise _Cancelled()
        _update_job(job_id, state="processing", progress=0.999, speed=0, eta=0)
        _host_merge(video_path, audio_path, merged_path)
        title = str(summary.get("title") or video_info.get("title") or "video")
        media_id = str(summary.get("id") or video_info.get("id") or job_id)
        final_name = (
            f"{_sanitize_filename_part(title, 80)} "
            f"[{_sanitize_filename_part(media_id, 32)}].mp4"
        )
        final_path = _downloads_dir / final_name
        merged_path.replace(final_path)
        entry = _register_file(
            final_path,
            video_info,
            str(video_entry["format_id"]),
            "video",
            url,
            str(video_entry.get("label") or ""),
        )
        _update_job(
            job_id,
            state="finished",
            progress=1.0,
            downloaded_bytes=entry["size"],
            total_bytes=entry["size"],
            speed=0,
            eta=0,
            filename=entry["name"],
            file_id=entry["id"],
            title=entry["title"],
        )
        _host_call("download_finished", entry["title"], entry["name"])
    finally:
        for path in (video_path, audio_path, merged_path):
            if path is None:
                continue
            try:
                path.unlink(missing_ok=True)
            except OSError:
                pass


# --------------------------------------------------------------------------
# Library persistence


def _library_file() -> Path:
    assert _data_dir is not None
    return _data_dir / "library.json"


def _save_library_locked() -> None:
    payload = list(_files.values())
    temp = _library_file().with_suffix(".json.tmp")
    temp.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    temp.replace(_library_file())


def _load_library() -> None:
    assert _downloads_dir is not None
    path = _library_file()
    if not path.exists():
        return
    try:
        entries = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return
    if not isinstance(entries, list):
        return
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        file_id = entry.get("id")
        name = entry.get("name")
        if not isinstance(file_id, str) or not isinstance(name, str) or "/" in name or "\\" in name:
            continue
        target = _downloads_dir / name
        if not target.is_file():
            continue
        entry["size"] = target.stat().st_size
        _files[file_id] = entry


def _register_file(
    path: Path, info: dict, format_id: str, kind: str, source_url: str, format_label: str = ""
) -> dict:
    ext = path.suffix.lstrip(".").lower()
    duration = info.get("duration")
    entry = {
        "id": uuid.uuid4().hex[:12],
        "name": path.name,
        "size": path.stat().st_size,
        "ext": ext,
        "mime": extension_mime(ext),
        "title": str(info.get("title") or path.stem),
        "uploader": str(info.get("uploader") or info.get("channel") or ""),
        "source_url": source_url,
        "format_id": format_id,
        "format_label": format_label,
        "kind": kind,
        "duration": int(round(duration)) if isinstance(duration, (int, float)) else None,
        "created_at": int(time.time()),
    }
    with _files_lock:
        for existing_id, existing in _files.items():
            if existing.get("name") == path.name:
                entry["id"] = existing_id
                entry["created_at"] = existing.get("created_at", entry["created_at"])
                break
        _files[entry["id"]] = entry
        _save_library_locked()
    return entry


def _delete_file(file_id: str) -> bool:
    with _files_lock:
        entry = _files.pop(file_id, None)
        if entry is None:
            return False
        _save_library_locked()
    if _downloads_dir is not None:
        try:
            (_downloads_dir / entry["name"]).unlink(missing_ok=True)
        except OSError:
            pass
    return True


# --------------------------------------------------------------------------
# Download jobs


def _public_job(job: dict) -> dict:
    return {
        "id": job["id"],
        "state": job["state"],
        "url": job.get("url", ""),
        "format_id": job.get("format_id"),
        "title": job.get("title", ""),
        "thumbnail": job.get("thumbnail"),
        "kind": job.get("kind"),
        "progress": job.get("progress"),
        "downloaded_bytes": job.get("downloaded_bytes", 0),
        "total_bytes": job.get("total_bytes"),
        "speed": job.get("speed"),
        "eta": job.get("eta"),
        "filename": job.get("filename"),
        "file_id": job.get("file_id"),
        "error": job.get("error"),
        "created_at": job.get("created_at", 0),
        "updated_at": job.get("updated_at", 0),
    }


def _sync_journal(job_id: str, *, force: bool = False) -> None:
    journal = _journal
    if journal is None:
        return
    with _jobs_lock:
        job = _jobs.get(job_id)
        if job is None:
            return
        now = int(time.time())
        last = _journal_saved_at.get(job_id, 0)
        if not force and now == last:
            return
        _journal_saved_at[job_id] = now
        fields = {key: value for key, value in _public_job(job).items() if key != "id"}
    try:
        journal.update(job_id, **fields)
    except Exception:
        pass


def _update_job(job_id: str, **fields) -> None:
    with _jobs_lock:
        job = _jobs.get(job_id)
        if job is None:
            return
        old_state = job.get("state")
        job.update(fields)
        job["updated_at"] = int(time.time())
        state = job.get("state")
        force = state != old_state or state in ("finished", "error", "cancelled", "interrupted")
    _sync_journal(job_id, force=force)


def _get_job(job_id: str) -> dict | None:
    with _jobs_lock:
        job = _jobs.get(job_id)
        return dict(job) if job is not None else None


def _create_job(url: str, format_id: str | None) -> str:
    job_id = uuid.uuid4().hex[:12]
    now = int(time.time())
    with _jobs_lock:
        # Keep memory bounded: forget the oldest finished jobs.
        if len(_jobs) > 80:
            for old_id in sorted(_jobs, key=lambda key: _jobs[key].get("created_at", 0)):
                if _jobs[old_id]["state"] in ("finished", "error", "cancelled"):
                    del _jobs[old_id]
                if len(_jobs) <= 60:
                    break
        _jobs[job_id] = {
            "id": job_id,
            "state": "queued",
            "url": url,
            "format_id": format_id,
            "progress": None,
            "downloaded_bytes": 0,
            "total_bytes": None,
            "speed": None,
            "eta": None,
            "created_at": now,
            "updated_at": now,
            "cancel": False,
        }
        snapshot = _public_job(_jobs[job_id])
    journal = _journal
    if journal is not None:
        try:
            journal.begin(job_id, kind="download", payload=snapshot)
            _journal_saved_at[job_id] = now
        except Exception:
            pass
    return job_id


def _on_progress(job_id: str, data: dict) -> None:
    with _jobs_lock:
        job = _jobs.get(job_id)
        cancel = bool(job and job.get("cancel"))
    if cancel:
        raise _Cancelled()
    status = data.get("status")
    fields: dict = {}
    if status == "downloading":
        downloaded = int(data.get("downloaded_bytes") or 0)
        total = data.get("total_bytes") or data.get("total_bytes_estimate")
        progress = None
        if total:
            progress = min(downloaded / float(total), 0.999)
        elif data.get("fragment_index") and data.get("fragment_count"):
            progress = min(data["fragment_index"] / float(data["fragment_count"]), 0.999)
        fields = {
            "state": "downloading",
            "progress": progress,
            "downloaded_bytes": downloaded,
            "total_bytes": int(total) if total else None,
            "speed": data.get("speed"),
            "eta": data.get("eta"),
        }
    elif status == "finished":
        total = data.get("total_bytes") or data.get("downloaded_bytes") or 0
        fields = {
            "state": "processing",
            "progress": 0.999,
            "downloaded_bytes": int(total),
            "total_bytes": int(total) if total else None,
            "speed": 0,
            "eta": 0,
        }
    if fields:
        _update_job(job_id, **fields)


def _is_cancelled(job_id: str) -> bool:
    with _jobs_lock:
        job = _jobs.get(job_id)
        return bool(job and job.get("cancel"))


def _run_download(job_id: str, url: str, format_id: str | None) -> None:
    assert _downloads_dir is not None
    try:
        if _is_cancelled(job_id):
            raise _Cancelled()
        _update_job(job_id, state="extracting")
        yt_dlp = _yt_dlp()
        info = _extract_info(url)
        if _is_cancelled(job_id):
            raise _Cancelled()
        summary = summarize_info(info)
        available = {entry["format_id"]: entry for entry in summary["formats"]}
        if not available:
            raise _UserError("no downloadable format was found for this URL")
        chosen = format_id or summary.get("best_format_id")
        if chosen not in available:
            raise _UserError(f"format {chosen!r} is not available for download")
        chosen_entry = available[chosen]
        _update_job(
            job_id,
            state="queued",
            format_id=chosen,
            title=summary["title"],
            thumbnail=summary["thumbnail"],
            kind=chosen_entry["kind"],
            total_bytes=chosen_entry.get("size_bytes"),
            progress=0.0,
        )
        _host_call("download_started", job_id, summary["title"])

        if chosen_entry.get("requires_merge"):
            audio_entry = _best_audio_entry(summary)
            if audio_entry is None:
                raise _UserError("this video format has no separate audio stream to merge")
            _download_merged(job_id, url, summary, chosen_entry, audio_entry)
            return

        params = _base_params()
        params.update(
            {
                "format": chosen,
                "outtmpl": str(_downloads_dir / "%(title).80s [%(id)s].%(ext)s"),
                "progress_hooks": [lambda data: _on_progress(job_id, data)],
                "continuedl": True,
                "overwrites": False,
            }
        )
        with yt_dlp.YoutubeDL(params) as ydl:
            # Extract again with the chosen format fixed: the processed info
            # from the validation step carries a default ``requested_formats``
            # selection, and reusing it would ignore the chosen format.
            downloaded = ydl.extract_info(url, download=True)
        if not isinstance(downloaded, dict):
            raise _UserError("yt-dlp returned no download information")

        path = _downloaded_filepath(downloaded)
        if path is None:
            raise _UserError("download finished but the output file was not reported")
        if not path.is_file():
            raise _UserError(f"downloaded file is missing: {path.name}")
        if path.parent.resolve() != _downloads_dir.resolve():
            # Some post-processors write next to the template; move if needed.
            target = _downloads_dir / path.name
            path.replace(target)
            path = target
        entry = _register_file(
            path,
            downloaded,
            chosen,
            chosen_entry["kind"],
            url,
            str(chosen_entry.get("label") or ""),
        )
        _update_job(
            job_id,
            state="finished",
            progress=1.0,
            downloaded_bytes=entry["size"],
            total_bytes=entry["size"],
            speed=0,
            eta=0,
            filename=entry["name"],
            file_id=entry["id"],
            title=entry["title"],
        )
        _host_call("download_finished", entry["title"], entry["name"])
    except _Cancelled:
        _update_job(job_id, state="cancelled", error=None, speed=0, eta=None)
    except _UserError as exc:
        _update_job(job_id, state="error", error=str(exc), speed=0, eta=None)
    except Exception as exc:  # yt-dlp DownloadError and unexpected failures
        with _jobs_lock:
            cancelled = bool(_jobs.get(job_id, {}).get("cancel"))
        if cancelled:
            _update_job(job_id, state="cancelled", error=None, speed=0, eta=None)
        else:
            _update_job(job_id, state="error", error=_clean_error(exc), speed=0, eta=None)


# --------------------------------------------------------------------------
# HTTP API


class _Handler(BaseHTTPRequestHandler):
    server_version = "ytdlp-core/" + VERSION

    def log_message(self, format: str, *args) -> None:  # noqa: A002
        sys.stdout.write("%s - %s\n" % (self.address_string(), format % args))

    def _send_json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _authorized(self) -> bool:
        return self.headers.get("Authorization", "") == f"Bearer {_token}"

    def _read_json(self) -> dict:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length < 0 or length > MAX_BODY_BYTES:
            raise _UserError("request body is too large")
        if length == 0:
            return {}
        try:
            payload = json.loads(self.rfile.read(length))
        except (ValueError, json.JSONDecodeError) as exc:
            raise _UserError("invalid JSON body") from exc
        if not isinstance(payload, dict):
            raise _UserError("JSON body must be an object")
        return payload

    def _require_auth(self) -> bool:
        if self._authorized():
            return True
        self._send_json(401, {"error": "unauthorized"})
        return False

    def _send_file(self, entry: dict) -> None:
        assert _downloads_dir is not None
        path = _downloads_dir / entry["name"]
        if not path.is_file():
            self._send_json(404, {"error": "file is no longer on disk"})
            return
        size = path.stat().st_size
        self.send_response(200)
        self.send_header("Content-Type", entry.get("mime") or "application/octet-stream")
        self.send_header("Content-Length", str(size))
        self.send_header("Content-Disposition", f"attachment; filename*=UTF-8''{quote(entry['name'])}")
        self.end_headers()
        try:
            with path.open("rb") as handle:
                while True:
                    chunk = handle.read(64 * 1024)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_GET(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path == "/health":
            with _files_lock:
                file_count = len(_files)
            cookies = _cookie_status()
            self._send_json(
                200,
                {
                    "status": "ok",
                    "version": VERSION,
                    "python": sys.version.split()[0],
                    "yt_dlp": _yt_dlp_version(),
                    "files": file_count,
                    "cookies": cookies["present"],
                    "cookies_bytes": cookies["bytes"],
                    "ffmpeg": False,
                },
            )
            return
        if not path.startswith("/api/v1/"):
            self._send_json(404, {"error": "not found"})
            return
        if not self._require_auth():
            return

        if path == "/api/v1/jobs":
            with _jobs_lock:
                jobs = [_public_job(job) for job in _jobs.values()]
            jobs.sort(key=lambda item: item["created_at"], reverse=True)
            self._send_json(200, {"jobs": jobs})
            return

        if path.startswith("/api/v1/jobs/"):
            job = _get_job(path[len("/api/v1/jobs/"):])
            if job is None:
                self._send_json(404, {"error": "job not found"})
                return
            self._send_json(200, {"job": _public_job(job)})
            return

        if path == "/api/v1/cookies":
            self._send_json(200, _cookie_status())
            return

        if path == "/api/v1/files":
            with _files_lock:
                files = sorted(_files.values(), key=lambda item: item.get("created_at", 0), reverse=True)
            self._send_json(200, {"files": [dict(entry) for entry in files]})
            return

        if path.startswith("/api/v1/files/"):
            rest = path[len("/api/v1/files/"):]
            if rest.endswith("/content"):
                file_id = rest[: -len("/content")]
                with _files_lock:
                    entry = dict(_files.get(file_id) or {}) or None
                if not entry:
                    self._send_json(404, {"error": "file not found"})
                    return
                self._send_file(entry)
                return

        self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if not path.startswith("/api/v1/"):
            self._send_json(404, {"error": "not found"})
            return
        if not self._require_auth():
            return

        if path == "/api/v1/info":
            try:
                payload = self._read_json()
                url = _validate_url(payload.get("url"))
                summary = _summarize(url)
            except _UserError as exc:
                self._send_json(400, {"error": str(exc)})
                return
            self._send_json(200, summary)
            return

        if path == "/api/v1/download":
            try:
                payload = self._read_json()
                url = _validate_url(payload.get("url"))
                raw_format = payload.get("format_id")
                format_id = None
                if raw_format not in (None, ""):
                    if not isinstance(raw_format, (str, int)):
                        raise _UserError("format_id must be a string")
                    format_id = str(raw_format)
            except _UserError as exc:
                self._send_json(400, {"error": str(exc)})
                return
            job_id = _create_job(url, format_id)
            worker = threading.Thread(
                target=_run_download,
                args=(job_id, url, format_id),
                name=f"ytdlp-download-{job_id}",
                daemon=True,
            )
            worker.start()
            with _jobs_lock:
                job = _public_job(_jobs[job_id])
            self._send_json(202, {"job": job})
            return

        if path.startswith("/api/v1/jobs/") and path.endswith("/cancel"):
            job_id = path[len("/api/v1/jobs/"): -len("/cancel")]
            with _jobs_lock:
                job = _jobs.get(job_id)
                if job is not None:
                    job["cancel"] = True
                    snapshot = _public_job(job)
                else:
                    snapshot = None
            if snapshot is None:
                self._send_json(404, {"error": "job not found"})
                return
            self._send_json(200, {"job": snapshot})
            return

        self._send_json(404, {"error": "not found"})

    def do_DELETE(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if not path.startswith("/api/v1/"):
            self._send_json(404, {"error": "not found"})
            return
        if not self._require_auth():
            return
        if path == "/api/v1/cookies":
            deleted = _remove_cookies()
            status = _cookie_status()
            self._send_json(200, {"deleted": deleted, **status})
            return
        if path.startswith("/api/v1/files/"):
            file_id = path[len("/api/v1/files/"):]
            if _delete_file(file_id):
                with _jobs_lock:
                    for job in _jobs.values():
                        if job.get("file_id") == file_id:
                            job["file_id"] = None
                self._send_json(200, {"deleted": file_id})
            else:
                self._send_json(404, {"error": "file not found"})
            return
        self._send_json(404, {"error": "not found"})


# --------------------------------------------------------------------------
# Service lifecycle


def _load_journal_locked(journal: JobJournal) -> None:
    for record in journal.all():
        job = {
            "id": record["id"],
            "state": record.get("state", "queued"),
            "url": record.get("url", ""),
            "format_id": record.get("format_id"),
            "progress": record.get("progress"),
            "downloaded_bytes": record.get("downloaded_bytes", 0),
            "total_bytes": record.get("total_bytes"),
            "speed": record.get("speed"),
            "eta": record.get("eta"),
            "created_at": record.get("created_at", 0),
            "updated_at": record.get("updated_at", 0),
            "cancel": False,
        }
        for key in ("title", "thumbnail", "kind", "filename", "file_id", "error"):
            if key in record:
                job[key] = record[key]
        _jobs[job["id"]] = job
    journal.prune(80)


def start(data_dir: str, token: str) -> int:
    """Start the loopback service and return its ephemeral port."""
    global _server, _thread, _data_dir, _downloads_dir, _token, _journal
    with _lock:
        if _server is not None:
            return int(_server.server_address[1])
        if not data_dir:
            raise ValueError("data_dir is required")
        if not token:
            raise ValueError("token is required")
        directory = Path(data_dir)
        directory.mkdir(parents=True, exist_ok=True)
        downloads = directory / "downloads"
        downloads.mkdir(parents=True, exist_ok=True)
        _data_dir = directory
        _downloads_dir = downloads
        _token = token
        with _files_lock:
            _files.clear()
        journal = JobJournal(directory, filename="jobs.json")
        journal.recover()
        _journal = journal
        with _jobs_lock:
            _jobs.clear()
            _journal_saved_at.clear()
            _load_journal_locked(journal)
        _load_library()
        server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
        server.daemon_threads = True
        thread = threading.Thread(target=server.serve_forever, name="ytdlp-core", daemon=True)
        thread.start()
        _server = server
        _thread = thread
        _host_call("engine_started", VERSION)
        return int(server.server_address[1])


def stop() -> None:
    """Stop the loopback service. Safe to call when already stopped."""
    global _server, _thread, _token, _journal
    with _lock:
        server, thread = _server, _thread
        _server = None
        _thread = None
        _token = ""
    with _jobs_lock:
        for job in _jobs.values():
            job["cancel"] = True
    if server is None:
        _journal = None
        return
    server.shutdown()
    server.server_close()
    if thread is not None:
        thread.join(timeout=5)
    _journal = None


def version() -> str:
    """Return the core version."""
    return VERSION
