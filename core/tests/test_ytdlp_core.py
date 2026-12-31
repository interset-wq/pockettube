from __future__ import annotations

import json
import os
import sys
import tempfile
import time
import types
import unittest
import urllib.error
import urllib.request
from pathlib import Path

CORE_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = CORE_ROOT.parent
sys.path.insert(0, str(CORE_ROOT / "src"))


def _find_droidpy_runtime() -> Path | None:
    candidates: list[Path] = []
    env_root = os.environ.get("DROIDPY_ROOT")
    if env_root:
        candidates.append(Path(env_root))
    try:
        import droidpy

        candidates.append(Path(droidpy.__file__).resolve().parent.parent)
    except ImportError:
        pass
    candidates.extend([
        REPO_ROOT.parent / "pymobile",
        REPO_ROOT.parent / "droidpy",
    ])
    for base in candidates:
        runtime = base / "droidpy" / "runtime"
        if (runtime / "droidpy_recovery.py").is_file():
            return runtime
    return None


_runtime_dir = _find_droidpy_runtime()
if _runtime_dir is not None:
    sys.path.insert(0, str(_runtime_dir))

from ytdlp_core import api as typed_api  # noqa: E402
from ytdlp_core import service  # noqa: E402
from ytdlp_core.formats import (  # noqa: E402
    classify_format,
    extension_mime,
    human_size,
    summarize_info,
)


def request(method: str, url: str, *, token: str | None = None, body: dict | None = None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    if token is not None:
        req.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            raw = response.read()
            content_type = response.headers.get("Content-Type", "")
            if "application/json" in content_type:
                return response.status, json.loads(raw.decode("utf-8"))
            return response.status, raw
    except urllib.error.HTTPError as error:
        try:
            return error.code, json.loads(error.read().decode("utf-8"))
        finally:
            error.close()


SAMPLE_INFO = {
    "id": "demo",
    "title": "Demo clip",
    "uploader": "Tester",
    "duration": 12.5,
    "thumbnail": "https://example.invalid/thumb.jpg",
    "webpage_url": "https://example.invalid/watch?v=demo",
    "extractor": "Fake",
    "formats": [
        {
            "format_id": "18",
            "ext": "mp4",
            "width": 640,
            "height": 360,
            "fps": 25,
            "vcodec": "avc1.64001E",
            "acodec": "mp4a.40.2",
            "filesize": 1000,
            "tbr": 500,
            "protocol": "https",
        },
        {
            "format_id": "22",
            "ext": "mp4",
            "width": 1280,
            "height": 720,
            "fps": 30,
            "vcodec": "avc1.640028",
            "acodec": "mp4a.40.2",
            "filesize_approx": 5000,
            "tbr": 1500,
            "protocol": "https",
        },
        {
            "format_id": "30280",
            "ext": "m4a",
            "vcodec": "none",
            "acodec": "mp4a.40.2",
            "abr": 192,
            "filesize": 400,
            "protocol": "https",
        },
        {
            "format_id": "137",
            "ext": "mp4",
            "width": 1920,
            "height": 1080,
            "fps": 30,
            "vcodec": "avc1.640028",
            "acodec": "none",
            "filesize": 9000,
            "protocol": "https",
        },
        {
            "format_id": "storyboard-1",
            "ext": "mhtml",
            "vcodec": "none",
            "acodec": "none",
            "protocol": "mhtml",
        },
    ],
}


class FakeLogger:
    pass


class FakeYDL:
    fail_for_url = None
    last_params = None

    def __init__(self, params):
        self.params = params
        FakeYDL.last_params = params

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def _download(self, info):
        hook = self.params["progress_hooks"][0]
        fmt_id = str(self.params.get("format") or "22")
        entry = next(
            (fmt for fmt in SAMPLE_INFO["formats"] if str(fmt.get("format_id")) == fmt_id),
            {},
        )
        ext = str(entry.get("ext") or "mp4")
        if fmt_id == "137":
            data = b"V" * 900
        elif fmt_id == "30280":
            data = b"A" * 400
        else:
            data = b"0123456789" * 11
        template = str(self.params["outtmpl"])
        out = Path(
            template.replace("%(title).80s", "Demo clip")
            .replace("%(id)s", "demo")
            .replace("%(ext)s", ext)
        )
        total = len(data)
        hook(
            {
                "status": "downloading",
                "downloaded_bytes": total // 2,
                "total_bytes": total,
                "speed": 2048.0,
                "eta": 3,
            }
        )
        out.write_bytes(data)
        hook({"status": "finished", "total_bytes": total, "filename": str(out)})
        payload = json.loads(json.dumps(info))
        payload["requested_downloads"] = [{"filepath": str(out)}]
        return payload

    def extract_info(self, url, download=False, process=True):
        if FakeYDL.fail_for_url and url == FakeYDL.fail_for_url:
            raise RuntimeError("ERROR: [Fake] boom")
        if not download:
            payload = json.loads(json.dumps(SAMPLE_INFO))
            if process:
                payload["format_id"] = "22"
                payload["requested_formats"] = [payload["formats"][1]]
            return payload
        return self._download(SAMPLE_INFO)


def fake_yt_dlp_module():
    module = types.SimpleNamespace()
    module.YoutubeDL = FakeYDL
    module.version = types.SimpleNamespace(__version__="fake-1.0")
    return module


class FormatSummaryTests(unittest.TestCase):
    def test_classify_format_kinds(self):
        self.assertEqual(classify_format({"format_id": "18", "ext": "mp4", "vcodec": "avc1", "acodec": "mp4a"}), "video")
        self.assertEqual(classify_format({"format_id": "1", "ext": "m4a", "vcodec": "none", "acodec": "mp4a"}), "audio")
        self.assertEqual(
            classify_format({"format_id": "2", "ext": "mp4", "vcodec": "avc1", "acodec": "none"}),
            "video_only",
        )
        self.assertEqual(
            classify_format({"format_id": "0", "ext": "mp4", "width": 360, "height": 640, "vcodec": None, "acodec": None}),
            "video",
        )
        self.assertIsNone(classify_format({"format_id": "x", "ext": "mhtml", "vcodec": "none", "acodec": "none"}))
        self.assertIsNone(classify_format({"format_id": "storyboard-0", "ext": "mp4", "vcodec": "none", "acodec": "none"}))
        self.assertEqual(
            classify_format({"format_id": "a", "ext": "webm", "resolution": "audio only", "vcodec": "none", "acodec": "opus"}),
            "audio",
        )
        # Direct media links (for example http://host/sample.mp4) have no dimensions or codecs.
        self.assertEqual(
            classify_format({"format_id": "mp4", "ext": "mp4", "vcodec": None, "acodec": None, "video_ext": "mp4"}),
            "video",
        )
        self.assertEqual(
            classify_format({"format_id": "m4a", "ext": "m4a", "vcodec": None, "acodec": None}),
            "audio",
        )

    def test_summarize_sorts_filters_and_counts_merge_only(self):
        summary = summarize_info(SAMPLE_INFO)
        self.assertEqual(summary["title"], "Demo clip")
        self.assertEqual(summary["duration"], 12)
        self.assertEqual(summary["best_format_id"], "22")
        self.assertEqual(summary["merge_only_formats"], 1)
        self.assertEqual(
            [item["format_id"] for item in summary["formats"]],
            ["137", "22", "18", "30280"],
        )
        merged_video, video, compact, audio = summary["formats"]
        self.assertEqual(merged_video["kind"], "video")
        self.assertTrue(merged_video["requires_merge"])
        self.assertEqual(merged_video["label"], "1080p")
        self.assertIn("merges audio", merged_video["detail"])
        self.assertEqual(video["kind"], "video")
        self.assertFalse(video["requires_merge"])
        self.assertEqual(compact["label"], "360p")
        self.assertEqual(video["label"], "720p")
        self.assertIn("H.264 + AAC", video["detail"])
        self.assertIn("~4.9 KB", video["detail"])
        self.assertEqual(audio["kind"], "audio")
        self.assertEqual(audio["label"], "192 kbps")
        self.assertIn("M4A · AAC", audio["detail"])
        self.assertEqual(summary["video_format_count"], 3)
        self.assertEqual(summary["audio_format_count"], 1)

    def test_best_format_prefers_combined_then_merged_video_then_audio(self):
        audio = {
            "format_id": "30280",
            "ext": "m4a",
            "vcodec": "none",
            "acodec": "mp4a.40.2",
            "abr": 192,
        }
        video_only = {
            "format_id": "30080",
            "ext": "mp4",
            "width": 1920,
            "height": 1080,
            "vcodec": "avc1.640028",
            "acodec": "none",
        }
        summary = summarize_info({"id": "bili", "title": "Bili", "formats": [audio, video_only]})
        self.assertEqual(summary["best_format_id"], "30080")
        self.assertEqual(summary["merge_only_formats"], 1)
        audio_only = summarize_info({"id": "a", "title": "Audio", "formats": [audio]})
        self.assertEqual(audio_only["best_format_id"], "30280")

    def test_thumbnail_fallback_and_helpers(self):
        info = {
            "id": "x",
            "title": "No direct thumb",
            "thumbnails": [
                {"url": "https://example.invalid/small.jpg", "width": 120},
                {"url": "https://example.invalid/mid.jpg", "width": 640},
                {"url": "https://example.invalid/big.jpg", "width": 1920},
            ],
        }
        summary = summarize_info(info)
        self.assertEqual(summary["thumbnail"], "https://example.invalid/mid.jpg")
        self.assertEqual(summary["formats"], [])
        self.assertEqual(human_size(1536), "1.5 KB")
        self.assertEqual(human_size(None), "")
        self.assertEqual(extension_mime("m4a"), "audio/mp4")
        self.assertEqual(extension_mime("bin"), "application/octet-stream")

    def test_raw_extractor_formats_get_size_estimates_from_tbr(self):
        summary = summarize_info(
            {
                "id": "raw",
                "title": "Raw info",
                "duration": 200,
                "formats": [
                    {
                        "format_id": "30216",
                        "ext": "m4a",
                        "vcodec": "none",
                        "acodec": "mp4a.40.5",
                        "abr": 44.0,
                        "tbr": 44.0,
                    }
                ],
            }
        )
        audio = summary["formats"][0]
        self.assertEqual(audio["size_bytes"], 44 * 1000 // 8 * 200)
        self.assertFalse(audio["size_exact"])
        self.assertIn("~1.0 MB", audio["detail"])

    def test_best_audio_prefers_aac_for_mp4_merge(self):
        summary = {
            "formats": [
                {"kind": "audio", "format_id": "opus", "ext": "webm", "acodec": "opus"},
                {"kind": "audio", "format_id": "aac", "ext": "m4a", "acodec": "mp4a.40.2"},
            ]
        }
        self.assertEqual(service._best_audio_entry(summary)["format_id"], "aac")

    def test_direct_media_link_has_placeholder_details(self):
        summary = summarize_info(
            {
                "id": "sample",
                "title": "sample",
                "formats": [
                    {"format_id": "mp4", "ext": "mp4", "vcodec": None, "acodec": None, "video_ext": "mp4"},
                    {"format_id": "m4a", "ext": "m4a", "vcodec": None, "acodec": None},
                ],
            }
        )
        video, audio = summary["formats"]
        self.assertEqual(video["kind"], "video")
        self.assertEqual(video["label"], "MP4")
        self.assertEqual(video["detail"], "Direct media file")
        self.assertEqual(audio["kind"], "audio")
        self.assertEqual(audio["detail"], "Direct audio file")
        self.assertEqual(summary["best_format_id"], "mp4")


class FakeYtdlpServiceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self._real_yt_dlp = service._yt_dlp
        service._yt_dlp = fake_yt_dlp_module
        FakeYDL.fail_for_url = None
        FakeYDL.last_params = None
        self.token = "secret-token"
        self.port = service.start(self.tmp.name, self.token)
        self.base = f"http://127.0.0.1:{self.port}"

    def tearDown(self):
        service.stop()
        service._yt_dlp = self._real_yt_dlp

    def _wait_job(self, job_id, states=("finished", "error", "cancelled")):
        deadline = time.time() + 5
        while time.time() < deadline:
            status, payload = request("GET", f"{self.base}/api/v1/jobs/{job_id}", token=self.token)
            self.assertEqual(status, 200)
            if payload["job"]["state"] in states:
                return payload["job"]
            time.sleep(0.02)
        self.fail("job did not reach a terminal state")

    def test_health_requires_no_token_and_reports_versions(self):
        status, payload = request("GET", f"{self.base}/health")
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "ok")
        self.assertEqual(payload["yt_dlp"], "fake-1.0")
        self.assertEqual(payload["version"], service.version())
        self.assertFalse(payload["ffmpeg"])
        self.assertFalse(payload["cookies"])
        self.assertEqual(payload["cookies_bytes"], 0)

    def test_api_requires_bearer_token(self):
        status, payload = request("GET", f"{self.base}/api/v1/jobs")
        self.assertEqual(status, 401)
        status, payload = request("GET", f"{self.base}/api/v1/jobs", token="wrong")
        self.assertEqual(status, 401)
        status, payload = request("GET", f"{self.base}/api/v1/files")
        self.assertEqual(status, 401)
        status, payload = request("GET", f"{self.base}/api/v1/cookies")
        self.assertEqual(status, 401)

    def test_cookies_are_discovered_passed_to_ytdlp_and_removed(self):
        cookies = Path(self.tmp.name) / "cookies.txt"
        cookies.write_text("# Netscape HTTP Cookie File\n", encoding="utf-8")
        status, payload = request("GET", f"{self.base}/api/v1/cookies", token=self.token)
        self.assertEqual(status, 200)
        self.assertTrue(payload["present"])
        self.assertEqual(payload["bytes"], cookies.stat().st_size)
        self.assertGreater(payload["modified_at"], 0)
        health = request("GET", f"{self.base}/health")[1]
        self.assertTrue(health["cookies"])
        self.assertEqual(health["cookies_bytes"], cookies.stat().st_size)

        status, _payload = request(
            "POST", f"{self.base}/api/v1/info", token=self.token, body={"url": "https://example.invalid/watch?v=demo"}
        )
        self.assertEqual(status, 200)
        self.assertEqual(FakeYDL.last_params.get("cookiefile"), str(cookies))

        status, payload = request("DELETE", f"{self.base}/api/v1/cookies", token=self.token)
        self.assertEqual(status, 200)
        self.assertTrue(payload["deleted"])
        self.assertFalse(payload["present"])
        self.assertFalse(cookies.exists())
        status, _payload = request(
            "POST", f"{self.base}/api/v1/info", token=self.token, body={"url": "https://example.invalid/watch?v=demo"}
        )
        self.assertEqual(status, 200)
        self.assertNotIn("cookiefile", FakeYDL.last_params)
        status, payload = request("DELETE", f"{self.base}/api/v1/cookies", token=self.token)
        self.assertEqual(status, 200)
        self.assertFalse(payload["deleted"])

    def test_host_callback_events_are_optional_and_allowlisted(self):
        events = []
        fake_android = types.ModuleType("droidpy_android")
        fake_android.has_host = lambda name: name == "pockettube"
        fake_android.call_host = lambda host, method, *args: events.append((host, method, args)) or True
        previous = sys.modules.get("droidpy_android")
        sys.modules["droidpy_android"] = fake_android
        try:
            status, payload = request(
                "POST",
                f"{self.base}/api/v1/download",
                token=self.token,
                body={"url": "https://example.invalid/watch?v=demo", "format_id": "18"},
            )
            self.assertEqual(status, 202)
            job = self._wait_job(payload["job"]["id"])
            self.assertEqual(job["state"], "finished", job)
        finally:
            if previous is None:
                sys.modules.pop("droidpy_android", None)
            else:
                sys.modules["droidpy_android"] = previous
        methods = [event[1] for event in events]
        self.assertIn("download_started", methods)
        self.assertIn("download_finished", methods)
        self.assertTrue(all(event[0] == "pockettube" for event in events))

    def test_info_returns_downloadable_formats(self):
        status, payload = request(
            "POST", f"{self.base}/api/v1/info", token=self.token, body={"url": "https://example.invalid/watch?v=demo"}
        )
        self.assertEqual(status, 200)
        self.assertEqual(payload["title"], "Demo clip")
        self.assertEqual(payload["merge_only_formats"], 1)
        self.assertEqual(
            [item["format_id"] for item in payload["formats"]],
            ["137", "22", "18", "30280"],
        )

    def test_info_rejects_bad_input_and_surfaces_extractor_errors(self):
        status, payload = request("POST", f"{self.base}/api/v1/info", token=self.token, body={"url": "ftp://x"})
        self.assertEqual(status, 400)
        self.assertIn("http", payload["error"])
        FakeYDL.fail_for_url = "https://example.invalid/broken"
        status, payload = request(
            "POST", f"{self.base}/api/v1/info", token=self.token, body={"url": FakeYDL.fail_for_url}
        )
        self.assertEqual(status, 400)
        self.assertEqual(payload["error"], "[Fake] boom")

    def test_download_lifecycle_file_listing_and_delete(self):
        status, payload = request(
            "POST", f"{self.base}/api/v1/info", token=self.token, body={"url": "https://example.invalid/watch?v=demo"}
        )
        self.assertEqual(status, 200)

        status, payload = request(
            "POST",
            f"{self.base}/api/v1/download",
            token=self.token,
            body={"url": "https://example.invalid/watch?v=demo", "format_id": "18"},
        )
        self.assertEqual(status, 202)
        job = self._wait_job(payload["job"]["id"])
        self.assertEqual(job["state"], "finished", job)
        self.assertEqual(job["progress"], 1.0)
        self.assertEqual(job["filename"], "Demo clip [demo].mp4")
        self.assertEqual(job["title"], "Demo clip")
        self.assertEqual(job["kind"], "video")
        file_id = job["file_id"]
        self.assertTrue(file_id)

        status, payload = request("GET", f"{self.base}/api/v1/files", token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual(len(payload["files"]), 1)
        entry = payload["files"][0]
        self.assertEqual(entry["id"], file_id)
        self.assertEqual(entry["size"], 110)
        self.assertEqual(entry["mime"], "video/mp4")
        self.assertEqual(entry["format_label"], "360p")
        self.assertEqual(entry["source_url"], "https://example.invalid/watch?v=demo")

        status, raw = request("GET", f"{self.base}/api/v1/files/{file_id}/content", token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual(raw, b"0123456789" * 11)

        status, payload = request("DELETE", f"{self.base}/api/v1/files/{file_id}", token=self.token)
        self.assertEqual(status, 200)
        status, payload = request("GET", f"{self.base}/api/v1/files", token=self.token)
        self.assertEqual(payload["files"], [])
        status, payload = request("DELETE", f"{self.base}/api/v1/files/{file_id}", token=self.token)
        self.assertEqual(status, 404)

    def test_download_merges_video_only_format_with_audio(self):
        merge_calls = []
        fake_android = types.ModuleType("droidpy_android")
        fake_android.has_host = lambda name: name == "pockettube"

        def call_host(host, method, *args):
            if method == "merge_media":
                video_path, audio_path, output_path = (Path(arg) for arg in args)
                merge_calls.append(
                    (
                        host,
                        video_path.name,
                        audio_path.name,
                        video_path.read_bytes(),
                        audio_path.read_bytes(),
                    )
                )
                output_path.write_bytes(video_path.read_bytes() + audio_path.read_bytes())
                return True
            return True

        fake_android.call_host = call_host
        previous = sys.modules.get("droidpy_android")
        sys.modules["droidpy_android"] = fake_android
        try:
            status, payload = request(
                "POST",
                f"{self.base}/api/v1/download",
                token=self.token,
                body={"url": "https://example.invalid/watch?v=demo", "format_id": "137"},
            )
            self.assertEqual(status, 202)
            job = self._wait_job(payload["job"]["id"])
        finally:
            if previous is None:
                sys.modules.pop("droidpy_android", None)
            else:
                sys.modules["droidpy_android"] = previous
        self.assertEqual(job["state"], "finished", job)
        self.assertEqual(job["format_id"], "137")
        self.assertEqual(job["kind"], "video")
        self.assertEqual(job["filename"], "Demo clip [demo].mp4")
        self.assertEqual(job["progress"], 1.0)
        self.assertEqual(len(merge_calls), 1)
        host, video_name, audio_name, video_bytes, audio_bytes = merge_calls[0]
        self.assertEqual(host, "pockettube")
        self.assertTrue(video_name.endswith("-video.mp4"))
        self.assertTrue(audio_name.endswith("-audio.m4a"))
        self.assertEqual(video_bytes, b"V" * 900)
        self.assertEqual(audio_bytes, b"A" * 400)
        downloads = Path(self.tmp.name) / "downloads"
        self.assertEqual([item.name for item in downloads.iterdir()], ["Demo clip [demo].mp4"])
        status, raw = request(
            "GET", f"{self.base}/api/v1/files/{job['file_id']}/content", token=self.token
        )
        self.assertEqual(status, 200)
        self.assertEqual(raw, b"V" * 900 + b"A" * 400)

    def test_download_merge_without_android_host_fails_cleanly(self):
        previous = sys.modules.pop("droidpy_android", None)
        try:
            status, payload = request(
                "POST",
                f"{self.base}/api/v1/download",
                token=self.token,
                body={"url": "https://example.invalid/watch?v=demo", "format_id": "137"},
            )
            self.assertEqual(status, 202)
            job = self._wait_job(payload["job"]["id"])
        finally:
            if previous is not None:
                sys.modules["droidpy_android"] = previous
        self.assertEqual(job["state"], "error")
        self.assertIn("Android app", job["error"])
        downloads = Path(self.tmp.name) / "downloads"
        self.assertEqual(list(downloads.iterdir()), [])

    def test_download_default_format_and_library_persists_across_restart(self):
        status, payload = request(
            "POST",
            f"{self.base}/api/v1/download",
            token=self.token,
            body={"url": "https://example.invalid/watch?v=demo"},
        )
        self.assertEqual(status, 202)
        job = self._wait_job(payload["job"]["id"])
        self.assertEqual(job["state"], "finished", job)
        self.assertEqual(job["format_id"], "22")

        service.stop()
        new_port = service.start(self.tmp.name, self.token)
        self.assertNotEqual(new_port, 0)
        base = f"http://127.0.0.1:{new_port}"
        status, payload = request("GET", f"{base}/api/v1/files", token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual([entry["name"] for entry in payload["files"]], ["Demo clip [demo].mp4"])
        status, payload = request("GET", f"{base}/api/v1/jobs", token=self.token)
        self.assertEqual(len(payload["jobs"]), 1)
        self.assertEqual(payload["jobs"][0]["id"], job["id"])
        self.assertEqual(payload["jobs"][0]["state"], "finished")
        self.assertEqual(payload["jobs"][0]["title"], "Demo clip")

    def test_unfinished_journal_entry_is_recovered_as_interrupted(self):
        service.stop()
        journal_path = Path(self.tmp.name) / "jobs.json"
        journal_path.write_text(
            json.dumps(
                {
                    "jobs": [
                        {
                            "id": "crashed-job",
                            "kind": "download",
                            "state": "downloading",
                            "url": "https://example.invalid/watch?v=demo",
                            "title": "Crashed download",
                            "progress": 0.4,
                            "created_at": 100,
                            "updated_at": 101,
                        }
                    ]
                }
            ),
            encoding="utf-8",
        )
        new_port = service.start(self.tmp.name, self.token)
        base = f"http://127.0.0.1:{new_port}"
        status, payload = request("GET", f"{base}/api/v1/jobs", token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual(len(payload["jobs"]), 1)
        job = payload["jobs"][0]
        self.assertEqual(job["id"], "crashed-job")
        self.assertEqual(job["state"], "interrupted")
        self.assertIn("Interrupted when the app process stopped", job["error"])
        self.assertEqual(job["title"], "Crashed download")
        persisted = json.loads(journal_path.read_text(encoding="utf-8"))
        self.assertEqual(persisted["jobs"][0]["state"], "interrupted")


class TypedApiTests(unittest.TestCase):
    def setUp(self):
        self.previous_yt_dlp = sys.modules.get("yt_dlp")
        self.previous_extractor = sys.modules.get("yt_dlp.extractor")

        class ExampleExtractor:
            """Example site extractor."""

            IE_NAME = "Example"

        class BilibiliExtractor:
            """Bilibili video site extractor."""

            IE_NAME = "Bilibili"

        class PlainExtractor:
            IE_NAME = "Plain"

        extractor_module = types.ModuleType("yt_dlp.extractor")
        extractor_module.gen_extractor_classes = lambda: [
            BilibiliExtractor,
            ExampleExtractor,
            PlainExtractor,
        ]
        yt_dlp_module = types.ModuleType("yt_dlp")
        yt_dlp_module.version = types.SimpleNamespace(__version__="fake-1.0")
        yt_dlp_module.extractor = extractor_module
        sys.modules["yt_dlp"] = yt_dlp_module
        sys.modules["yt_dlp.extractor"] = extractor_module

    def tearDown(self):
        for name, previous in (
            ("yt_dlp", self.previous_yt_dlp),
            ("yt_dlp.extractor", self.previous_extractor),
        ):
            if previous is None:
                sys.modules.pop(name, None)
            else:
                sys.modules[name] = previous

    def test_version_count_and_search(self):
        self.assertEqual(typed_api.yt_dlp_version(), "fake-1.0")
        self.assertEqual(typed_api.extractor_count(), 3)
        matches = typed_api.search_extractors("", 10)
        self.assertEqual([item.name for item in matches], ["Bilibili", "Example", "Plain"])
        self.assertEqual(matches[1].description, "Example site extractor.")
        self.assertEqual(matches[2].description, "yt-dlp extractor class PlainExtractor")
        filtered = typed_api.search_extractors("bili", 10)
        self.assertEqual([item.name for item in filtered], ["Bilibili"])
        self.assertEqual(len(typed_api.search_extractors("site", 1)), 1)
        self.assertEqual(typed_api.search_extractors("missing", 10), [])

    def test_host_ping_uses_explicit_host_contract(self):
        fake_android = types.ModuleType("droidpy_android")
        fake_android.has_host = lambda name: name == "pockettube"
        fake_android.call_host = lambda host, method, *args: f"{host}/{method}:{args[0]}"
        previous = sys.modules.get("droidpy_android")
        sys.modules["droidpy_android"] = fake_android
        try:
            self.assertEqual(typed_api.host_ping("hello"), "pockettube/ping:hello")
            fake_android.has_host = lambda name: False
            with self.assertRaises(RuntimeError):
                typed_api.host_ping("hello")
        finally:
            if previous is None:
                sys.modules.pop("droidpy_android", None)
            else:
                sys.modules["droidpy_android"] = previous


if __name__ == "__main__":
    unittest.main()
