"""Typed direct-call API for ytdlp_core (generated client bindings).

These functions are exposed through droidpy's Kotlin/Java bindings in addition
to the loopback HTTP service. They intentionally import yt-dlp lazily so host
unit tests and app startup stay fast.
"""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class ExtractorInfo:
    """One yt-dlp site extractor from the embedded Python package."""

    name: str
    description: str


def yt_dlp_version() -> str:
    """Return the yt-dlp package version from the embedded Python runtime."""
    import yt_dlp

    return str(getattr(getattr(yt_dlp, "version", None), "__version__", ""))


def extractor_count() -> int:
    """Count the yt-dlp extractors bundled in this app."""
    import yt_dlp.extractor as extractors

    return len(extractors.gen_extractor_classes())


def search_extractors(query: str, limit: int = 12) -> list[ExtractorInfo]:
    """Search bundled yt-dlp extractors by name or docstring."""
    import yt_dlp.extractor as extractors

    needle = query.strip().lower()
    maximum = max(1, min(int(limit), 50))
    matches: list[ExtractorInfo] = []
    seen: set[str] = set()
    for extractor in extractors.gen_extractor_classes():
        name = str(getattr(extractor, "IE_NAME", "") or "").strip()
        if not name or name in seen:
            continue
        description = " ".join((extractor.__doc__ or "").split())
        if not description:
            description = f"yt-dlp extractor class {extractor.__name__}"
        if needle and needle not in name.lower() and needle not in description.lower():
            continue
        seen.add(name)
        matches.append(ExtractorInfo(name=name, description=description[:180]))
    matches.sort(key=lambda item: item.name.lower())
    return matches[:maximum]


def host_ping(message: str) -> str:
    """Call the allowlisted Android host callback registered by PocketTube."""
    import droidpy_android as android

    if not android.has_host("pockettube"):
        raise RuntimeError("PocketTube host callback is not registered")
    return str(android.call_host("pockettube", "ping", message))
