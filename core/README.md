# ytdlp_core

`yt-dlp` packaged as an on-device Python core for PocketTube with droidpy. The
app normally talks to it over a loopback HTTP API, while a generated Kotlin
client also exposes selected direct JNI calls (no HTTP) for the extractor
catalog and host callback demo.

- Requirements: `yt-dlp==2026.12.12` (pure Python wheel) and
  `certifi==2026.11.20` for the CA bundle used by yt-dlp's HTTPS requests.
- Extras: `[android.extras]` enables `files`, `media_store`, `permissions`,
  `foreground_service`, `recovery`, `documents`, `clipboard`, `notifications`
  and `device`; generated helpers include `DroidpyFiles`,
  `DroidpyFileProvider`, `DroidpyMedia`, `DroidpyPermissions`,
  `DroidpyForegroundService`, `DroidpyDocuments`, `DroidpyClipboard`,
  `DroidpyNotifications` and `DroidpyDevice`. `recovery` ships
  `droidpy_recovery.py` in the AAR and journals jobs in
  `<data_dir>/jobs.json`.
- Typed bindings: `[bind]` with `language = "kotlin"` exports
  `YtdlpClient` (`ytDlpVersion`, `extractorCount`, `searchExtractors`,
  `hostPing`) and the `ExtractorInfo` data class. Every export also gets
  `*Async` (`CompletableFuture`) and `*Await` (Kotlin `suspend`) wrappers.
- Runtime: self-hosted CPython 3.14 payload from droidpy, `arm64-v8a` and
  `x86_64` in `droidpy.toml`; build one ABI at a time with
  `droidpy bind --abis <abi>`.
- The server is the standard library `ThreadingHTTPServer` bound to
  `127.0.0.1` on an ephemeral port.

## HTTP API

Every `/api/v1/*` request needs `Authorization: Bearer <token>`; `/health` is
public.

| Method | Path | Body / notes |
| --- | --- | --- |
| `GET` | `/health` | `{"status":"ok","version":"0.1.0","python":"3.14.8","yt_dlp":"2026.12.12","files":0,"cookies":false,"cookies_bytes":0,"ffmpeg":false}` |
| `GET` | `/api/v1/cookies` | cookie file status: `{"present":bool,"bytes":n,"modified_at":epoch}` |
| `DELETE` | `/api/v1/cookies` | remove `<data_dir>/cookies.txt`; returns `{"deleted":bool,present,...}` |
| `POST` | `/api/v1/info` | `{"url": "..."}` -> title, uploader, duration, thumbnail, extractor, `formats`, `merge_only_formats`, `best_format_id` |
| `POST` | `/api/v1/download` | `{"url": "...", "format_id": "..."}` -> `202 {"job": {...}}`; `format_id` is optional and validated against single-file formats |
| `GET` | `/api/v1/jobs` | `{"jobs": [...]}` newest first; persisted jobs are loaded after restart |
| `GET` | `/api/v1/jobs/<id>` | `{"job": {...}}` |
| `POST` | `/api/v1/jobs/<id>/cancel` | sets the cancel flag; the progress hook aborts the download |
| `GET` | `/api/v1/files` | persisted library (`<data_dir>/library.json`) |
| `GET` | `/api/v1/files/<id>/content` | raw file bytes with `Content-Type` from the extension |
| `DELETE` | `/api/v1/files/<id>` | removes the file and its library entry |

### Cookies for login-gated sites

If `<data_dir>/cookies.txt` exists, `_base_params()` passes it to yt-dlp as
`cookiefile` for both info extraction and downloads. The Android app imports a
Netscape `cookies.txt` through the generated `DroidpyDocuments` SAF picker and
`copyToFile` helper; it can inspect or remove it through the cookie endpoints.
An empty file is rejected by the app; the core treats any existing file as
present.

### Typed direct API (Kotlin)

`ytdlp_core.api` is exposed through the generated Kotlin `YtdlpClient` object:

| Binding | Result |
| --- | --- |
| `ytDlpVersion()` | embedded yt-dlp version string |
| `extractorCount()` | number of bundled yt-dlp extractor classes |
| `searchExtractors(query, limit)` | `List<ExtractorInfo(name, description)>` filtered by name/docstring; default limit 12, max 50 |
| `hostPing(message)` | calls the allowlisted `pockettube` Java host callback and returns its string reply |

The service also emits optional host callback events (`engine_started`,
`download_started`, `download_finished`) through `droidpy_android.call_host`
when the host is registered; errors are ignored so the core remains usable in
host tests and other apps.

### Format classification

yt-dlp formats are grouped by whether they can be saved in-process without ffmpeg:

- `video`: one file that already contains video (and audio, when yt-dlp reports it or for unknown-codec HLS/direct links);
- `video` with `requires_merge: true`: a video-only DASH stream (`acodec == "none"`). These are exposed as downloadable video choices and paired with the best audio-only format at download time;
- `audio`: audio-only (`vcodec == "none"`, `audio only` resolution, or a direct audio file);
- hidden: storyboards/images and `mhtml` formats. The count of video-only entries is returned as `merge_only_formats`.

`formats` are sorted by quality, deduplicated and capped (25 video, 10 audio). Each entry carries a display `label` (`720p`, `1080p60`, `192 kbps`, `MP4`) and `detail` line (`MP4 · H.264 + AAC · 45.5 MB`).

### Download jobs

- `state`: `queued` -> `extracting` (validation extraction) -> `queued` (format validated) -> `downloading` -> `processing` -> `finished`, or `error` / `cancelled`. Jobs left in an active state when the process stops are marked `interrupted` at the next `start()` and surfaced through `/api/v1/jobs` (they are not auto-resumed).
- `progress` is `downloaded / total` when the byte total is known, otherwise `fragment_index / fragment_count` for HLS, otherwise `null` (indeterminate).
- The download first extracts info to validate the chosen `format_id`, then extracts once more with that format fixed. Reusing the validation info is unsafe: a processed info dict already carries yt-dlp's default `requested_formats` selection, which would download the wrong stream.
- Formats with `requires_merge` download the video-only and best audio-only streams separately into temporary `.merge-<job>-*` files, then invoke the Android host callback `merge_media`. The app's `MediaMerger` remuxes MP4 video + AAC audio with `MediaExtractor`/`MediaMuxer` without re-encoding; temporary files are removed after success or failure. Host tests stub `droidpy_android` or assert the clean failure when no host is registered.
- yt-dlp is configured with `noplaylist`, `quit`, `no_warnings`, `noprogress` and `js_runtimes: {}`. External JS runtimes need subprocesses, which the in-process Android runtime cannot provide, so yt-dlp's YouTube challenge solver is disabled.

## Build

From the repository root (with droidpy installed or `DROIDPY_ROOT` set):

```bash
python3 -m droidpy preflight -p core
python3 -m droidpy bind -p core --abis arm64-v8a
python3 -m droidpy inspect core/dist/ytdlp_core-0.1.0-android.aar
```

`./scripts/build-android.sh <arm64|x86_64>` runs the bind and copies the AAR
into `android/app/libs/` before building the Flutter APK.

The single-ABI `arm64-v8a` AAR is about 12.2 MB with the self-hosted runtime
payload and extras. It contains yt-dlp, certifi, the standard library zip,
CPython 3.14, generated Java/Kotlin helpers, the Kotlin `YtdlpClient` bindings,
`droidpy_recovery.py` and the `YtdlpCore` bridge class. Apps consuming an AAR
must set `useLegacyPackaging = true` so Python extension modules are extracted
to `nativeLibraryDir`.

## Tests

`core/tests/test_ytdlp_core.py` runs on the host without yt-dlp installed: it
unit-tests format classification/summarisation, typed API helpers and host
callbacks, and drives the real HTTP server with a fake `yt_dlp` module (info,
auth, cookie file discovery/removal and `cookiefile` propagation, download
lifecycle, merge-only rejection, cancel, file content, delete, library
persistence, restart, persisted finished job, interrupted recovery and host
callback events).

```bash
python3 -m unittest discover -s core/tests -v
```

The tests need droidpy's bundled `droidpy_recovery.py` module. They find it via
an installed `droidpy` package, `DROIDPY_ROOT`, or a sibling `../pymobile` /
`../droidpy` checkout.

## Known limits

No ffmpeg: split video/audio streams are merged only through Android's
`MediaExtractor`/`MediaMuxer` when the codecs are MP4-compatible (for example
H.264/HEVC video + AAC audio such as Bilibili DASH); incompatible codecs fail
cleanly. No format conversion, thumbnails, or subtitles. No JS runtime: sites
that require solving player challenges may fail or expose fewer formats. Pure
Python only: no `curl-cffi`, `brotli` or `pycryptodomex` extras. No subprocesses.
Downloads live in the app's private files directory; the service stops when the
app process ends, leaving interrupted jobs recorded in `jobs.json`. The generated foreground service keeps the process alive while a
download is active but does not restart the Python service after process death.
In-process app export (MediaStore/SAF) is handled by the consumer UI, not the
core service.
