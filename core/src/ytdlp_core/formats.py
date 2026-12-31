"""Pure-Python helpers that turn yt-dlp info dicts into app-friendly data.

This module only uses the standard library so it can be unit-tested on the
host without yt-dlp installed.
"""

from __future__ import annotations

AUDIO_EXTS = {
    "aac", "aiff", "alac", "flac", "m4a", "mka", "mp3", "oga", "ogg", "opus", "wav", "wma",
}
VIDEO_EXTS = {
    "3gp", "avi", "flv", "m4v", "mkv", "mov", "mp4", "mpeg", "mpg", "ts", "webm", "wmv",
}

_CODEC_NAMES = {
    "ac-3": "AC-3",
    "av01": "AV1",
    "avc1": "H.264",
    "avc3": "H.264",
    "ec-3": "E-AC-3",
    "h264": "H.264",
    "h265": "H.265",
    "hev1": "H.265",
    "hvc1": "H.265",
    "mp3": "MP3",
    "mp4a": "AAC",
    "opus": "Opus",
    "vorbis": "Vorbis",
    "vp8": "VP8",
    "vp9": "VP9",
    "vp09": "VP9",
}

MAX_VIDEO_FORMATS = 25
MAX_AUDIO_FORMATS = 10


def human_size(size: object) -> str:
    """Format a byte count like ``45.5 MB``; return an empty string if unknown."""
    if not isinstance(size, (int, float)) or isinstance(size, bool) or size <= 0:
        return ""
    value = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            return f"{int(value)} B" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{int(size)} B"


def codec_label(codec: object) -> str:
    """Map a yt-dlp codec string (``avc1.640028``) to a short label (``H.264``)."""
    if not isinstance(codec, str) or not codec or codec == "none":
        return ""
    name = codec.split(".")[0].lower()
    return _CODEC_NAMES.get(name, name.upper()[:8])


def classify_format(fmt: dict) -> str | None:
    """Classify one yt-dlp format entry.

    Returns:
        ``"video"``: a single file that already contains video and audio
        ``"audio"``: an audio-only file
        ``"video_only"``: a video stream that needs a separate audio stream merged in-app
        ``None``: not a downloadable media format (storyboard, images, ...)
    """
    ext = str(fmt.get("ext") or "").lower()
    format_id = str(fmt.get("format_id") or "")
    if ext in {"mhtml", "json", "html", "jpg", "jpeg", "png", "webp", "gif"}:
        return None
    if format_id.startswith("storyboard"):
        return None
    if str(fmt.get("protocol") or "").startswith("mhtml"):
        return None

    vcodec = fmt.get("vcodec")
    acodec = fmt.get("acodec")
    resolution = str(fmt.get("resolution") or "").lower()

    if vcodec == "none" and acodec == "none":
        return None
    if vcodec == "none":
        return "audio" if acodec != "none" else None
    if "audio only" in resolution:
        return "audio" if acodec != "none" else None
    if acodec == "none":
        return "video_only"
    if vcodec is None and acodec is None:
        # Some extractors (AcFun HLS, direct media links) do not report codecs.
        if fmt.get("width") or fmt.get("height") or "x" in resolution:
            return "video"
        video_ext = str(fmt.get("video_ext") or "").lower()
        audio_ext = str(fmt.get("audio_ext") or "").lower()
        if video_ext and video_ext != "none":
            return "video"
        if audio_ext and audio_ext != "none":
            return "audio"
        if ext in AUDIO_EXTS:
            return "audio"
        if ext in VIDEO_EXTS:
            return "video"
        return None
    # Either both codecs are known, or one is unknown while the other is set.
    return "video"


def _number(value: object) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return float(value)


def _int(value: object) -> int | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return int(value)


def _format_entry(fmt: dict, kind: str, duration: float | None = None) -> dict:
    requires_merge = kind == "video_only"
    width = _int(fmt.get("width"))
    height = _int(fmt.get("height"))
    fps = _number(fmt.get("fps"))
    tbr = _number(fmt.get("tbr"))
    abr = _number(fmt.get("abr"))
    exact_size = _int(fmt.get("filesize"))
    approx_size = _int(fmt.get("filesize_approx"))
    if approx_size is None and tbr and duration:
        # Unprocessed extractor results omit filesize_approx; estimate it the
        # same way yt-dlp does during processing (bits per second / 8 * seconds).
        approx_size = int(tbr * 1000 / 8 * duration)
    size = exact_size if exact_size is not None else approx_size
    ext = str(fmt.get("ext") or "").lower()
    vlabel = codec_label(fmt.get("vcodec"))
    alabel = codec_label(fmt.get("acodec"))
    note = str(fmt.get("format_note") or "").strip()

    if kind in ("video", "video_only"):
        resolution = str(fmt.get("resolution") or "")
        if height:
            label = f"{height}p"
        elif resolution:
            label = resolution
        elif ext:
            label = ext.upper()
        else:
            label = "Video"
        if fps and fps >= 50:
            label += f"{int(round(fps))}"
        details = [ext.upper()]
        codecs = " + ".join(part for part in (vlabel, alabel) if part)
        if codecs:
            details.append(codecs)
        if tbr:
            details.append(f"{int(round(tbr))} kbps")
        if note:
            details.append(note)
    else:
        kbps = abr or tbr
        label = f"{int(round(kbps))} kbps" if kbps else "Audio"
        details = [ext.upper()]
        codec = alabel or vlabel
        if codec:
            details.append(codec)
        if abr and tbr and tbr > abr * 1.5:
            # Keep the total bitrate when it differs a lot from the audio bitrate.
            details.append(f"{int(round(tbr))} kbps total")
        if note:
            details.append(note)

    size_label = human_size(size)
    if size_label:
        details.append(("" if exact_size is not None else "~") + size_label)
    if requires_merge:
        details.append("merges audio")
    if len(details) == 1 and ext and details[0] == ext.upper():
        # Direct media links carry no codec or bitrate metadata.
        details = ["Direct audio file" if kind == "audio" else "Direct media file"]

    return {
        "format_id": str(fmt.get("format_id")),
        "kind": "video" if requires_merge else kind,
        "requires_merge": requires_merge,
        "ext": ext,
        "width": width,
        "height": height,
        "fps": round(fps, 2) if fps is not None else None,
        "vcodec": fmt.get("vcodec"),
        "acodec": fmt.get("acodec"),
        "vcodec_label": vlabel,
        "acodec_label": alabel,
        "tbr": round(tbr, 1) if tbr is not None else None,
        "abr": round(abr, 1) if abr is not None else None,
        "size_bytes": size,
        "size_exact": exact_size is not None,
        "protocol": str(fmt.get("protocol") or "https"),
        "format_note": note,
        "resolution": str(fmt.get("resolution") or ""),
        "label": label,
        "detail": " · ".join(details),
    }


def _dedupe_key(entry: dict) -> tuple:
    if entry["kind"] == "video":
        fps = entry["fps"] or 0
        return (
            "video",
            entry["ext"],
            entry["width"],
            entry["height"],
            int(round(fps)),
            entry["vcodec_label"],
            entry["acodec_label"],
        )
    return ("audio", entry["ext"], entry["acodec_label"], int(round(entry["abr"] or entry["tbr"] or 0)))


def _quality_key(entry: dict) -> tuple:
    return (
        entry["size_bytes"] or 0,
        entry["tbr"] or 0,
        entry["fps"] or 0,
    )


def pick_thumbnail(info: dict) -> str | None:
    """Pick a reasonably sized thumbnail URL from a yt-dlp info dict."""
    direct = info.get("thumbnail")
    if isinstance(direct, str) and direct:
        return direct
    thumbnails = info.get("thumbnails") or []
    best = None
    best_score = None
    for thumb in thumbnails:
        if not isinstance(thumb, dict):
            continue
        url = thumb.get("url")
        if not isinstance(url, str) or not url:
            continue
        width = _number(thumb.get("width")) or 0
        # Prefer images close to 640 px wide, then larger ones.
        score = abs(width - 640) if width else 10000
        if best_score is None or score < best_score:
            best, best_score = url, score
    return best


def summarize_info(info: dict) -> dict:
    """Build the JSON payload returned by the ``/api/v1/info`` endpoint."""
    raw_formats = info.get("formats")
    if not raw_formats:
        raw_formats = [info]
    duration = _number(info.get("duration"))

    videos: dict[tuple, dict] = {}
    audios: dict[tuple, dict] = {}
    merge_only = 0
    for fmt in raw_formats:
        if not isinstance(fmt, dict) or not fmt.get("format_id"):
            continue
        kind = classify_format(fmt)
        if kind is None:
            continue
        if kind == "video_only":
            merge_only += 1
        entry = _format_entry(fmt, kind, duration=duration)
        bucket = audios if kind == "audio" else videos
        key = _dedupe_key(entry)
        existing = bucket.get(key)
        if existing is None or _quality_key(entry) > _quality_key(existing):
            bucket[key] = entry

    video_list = sorted(
        videos.values(),
        key=lambda item: (
            -(item["height"] or 0),
            -(item["fps"] or 0),
            -(item["tbr"] or 0),
            -(item["size_bytes"] or 0),
        ),
    )
    audio_list = sorted(
        audios.values(),
        key=lambda item: (
            -(item["abr"] or item["tbr"] or 0),
            -(item["size_bytes"] or 0),
        ),
    )
    video_total = len(video_list)
    audio_total = len(audio_list)
    video_list = video_list[:MAX_VIDEO_FORMATS]
    audio_list = audio_list[:MAX_AUDIO_FORMATS]

    best_format_id = None
    combined_videos = [item for item in video_list if not item["requires_merge"]]
    if combined_videos:
        best_format_id = combined_videos[0]["format_id"]
    elif video_list:
        best_format_id = video_list[0]["format_id"]
    elif audio_list:
        best_format_id = audio_list[0]["format_id"]

    return {
        "id": str(info.get("id") or ""),
        "title": str(info.get("title") or info.get("id") or "Untitled"),
        "uploader": str(
            info.get("uploader") or info.get("channel") or info.get("creator") or ""
        ),
        "duration": int(round(duration)) if duration is not None else None,
        "thumbnail": pick_thumbnail(info),
        "webpage_url": str(info.get("webpage_url") or info.get("original_url") or ""),
        "extractor": str(info.get("extractor") or info.get("extractor_key") or ""),
        "formats": video_list + audio_list,
        "video_format_count": video_total,
        "audio_format_count": audio_total,
        "merge_only_formats": merge_only,
        "best_format_id": best_format_id,
    }


def downloadable_format_ids(info: dict) -> set[str]:
    """Format ids that can be downloaded in-process without ffmpeg."""
    ids: set[str] = set()
    for fmt in info.get("formats") or []:
        if not isinstance(fmt, dict) or not fmt.get("format_id"):
            continue
        if classify_format(fmt) in {"video", "video_only", "audio"}:
            ids.add(str(fmt["format_id"]))
    return ids


def extension_mime(ext: str) -> str:
    """Best-effort MIME type for a downloaded file extension."""
    mapping = {
        "mp4": "video/mp4",
        "m4v": "video/mp4",
        "webm": "video/webm",
        "mkv": "video/x-matroska",
        "mov": "video/quicktime",
        "flv": "video/x-flv",
        "3gp": "video/3gpp",
        "ts": "video/mp2t",
        "m4a": "audio/mp4",
        "mp3": "audio/mpeg",
        "aac": "audio/aac",
        "opus": "audio/ogg",
        "ogg": "audio/ogg",
        "oga": "audio/ogg",
        "wav": "audio/wav",
        "flac": "audio/flac",
    }
    return mapping.get((ext or "").lower().lstrip("."), "application/octet-stream")
