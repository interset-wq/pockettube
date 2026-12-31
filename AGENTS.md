# AGENTS.md

PocketTube is a standalone Flutter Android app (`dev.intersetwq.pockettube`) wrapping an on-device Python core (`ytdlp_core`, `dev.intersetwq.pockettube.core`) packaged into an AAR by droidpy. No iOS. See `README.md` for device verification history and `core/README.md` for the full core API/state model.

## Verify before finishing

CI runs these checks; use the same order:

```bash
python3 -m unittest discover -s core/tests -v
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

- `core/tests` runs on the host with a fake `yt_dlp` and needs droidpy's `droidpy_recovery.py` (installed `droidpy==1.0.0`, `DROIDPY_ROOT`, or sibling `../pymobile`/`../droidpy` checkout).
- Flutter tests use in-process `HttpServer` fakes; they need no emulator or running core.
- Do not put CJK characters in tracked text files: CI (`ci.yml`) rejects them. Keep source/output ASCII/English.

## Build and AARs

```bash
./scripts/build-android.sh arm64   # arm64-v8a
./scripts/build-android.sh x86_64  # x86_64
```

- Build exactly one ABI at a time and run builds sequentially (OOM risk); `android/app/build.gradle.kts` rejects platforms other than `android-arm64`/`android-x64`.
- The script runs `droidpy bind -p core --abis <abi>`, copies `core/dist/ytdlp_core-0.1.0-android.aar` into gitignored `android/app/libs/`, then `flutter build apk --release --target-platform ...`.
- After changing anything in `core/` (including `core/droidpy.toml` bindings/extras/requirements), rebuild the AAR with the script or `python3 -m droidpy bind -p core --abis <abi>` before building/testing the APK. A checked-in copy of the AAR does not exist. Media3 is a normal app Gradle dependency, so Kotlin/player changes only need the Flutter build.
- Requires JDK 17, Android SDK platform 36, Flutter 3.50.x (Dart 3.14), and droidpy 1.0.0 (`DROIDPY_ROOT` supported).
- Release builds use debug signing unless all four `DROIDPY_RELEASE_*` values are supplied via Gradle properties, `android/keystore.properties` (gitignored), or environment. Never commit keystores.

## Architecture

- Dart UI: `lib/main.dart` only wires `lib/src/app.dart`; `lib/src/core/` has `api.dart`, `format.dart`, `palette.dart` and the shared `nativeChannel`; `lib/src/features/` has one folder per tab plus `player/`; `lib/src/widgets/` has shared sheets. Keep Dart files under 1.5k lines. Material widgets are imported from `package:material_ui/material_ui.dart`, not `flutter/material.dart`. Tests import `package:pockettube/src/...`.
- Native bridge: `android/app/src/main/kotlin/dev/intersetwq/pockettube/MainActivity.kt` handles MethodChannel `dev.intersetwq.pockettube/native` and owns core startup, SAF import/export pickers, MediaStore export, foreground-service notifications, host callbacks and player dispatch. `NativePlayer.kt` owns the single Media3 ExoPlayer (`androidx.media3:media3-exoplayer:1.9.1`), exposes `playerOpen/playerPlay/playerPause/playerSeek/playerState/playerClose`, and renders video into a Flutter external texture via `TextureRegistry.createSurfaceProducer()` (returning `textureId` from `playerOpen`; `playerOpen` accepts `video`). Dart `PlayerScreen` shows `Texture(textureId: ...)` for video and skips the texture for audio; `PlayerController` polls `playerState` (~200 ms) and releases playback on dispose. Do not reintroduce a `TextureView` platform view: it stays black under Flutter TLHC. Player file names resolve through `MainActivity.resolveDownload` (private downloads dir only).
- Video/audio merge: `MediaMerger.kt` uses Android `MediaExtractor`/`MediaMuxer` to remux a DASH video-only stream plus the best audio-only stream into MP4 with no ffmpeg/re-encode. It is invoked from Python through the `pockettube` host callback method `merge_media(videoPath, audioPath, outputPath)`; paths must be direct children of `filesDir/ytdlp/downloads`. Core lists video-only formats as `kind: video` with `requires_merge: true` and `merge_only_formats` counts them; `service.py` prefers m4a/AAC audio over Opus/WebM for MP4 muxing, downloads both streams into `.merge-<job>-*` temp files, merges, sanitizes the final `Title [id].mp4`, and always removes temp files. `MediaMerger.supportedVideoMimes()` probes `addTrack` for `video/avc`, `video/hevc`, `video/av01`, `video/vp9`, exposed over MethodChannel as `mergeCapabilities`; `DownloadTab` hides merge formats whose codec MIME is unsupported by the device (for example AV1/VP9 on many API 31 devices). Keep this filtering when adding mergeable formats and keep `addTrack` failures mapped to a clear codec error. Host tests stub `droidpy_android` (see merge tests in `core/tests`). Keep merge implementation compatible with fragmented MP4 input.
- Python core: `core/src/ytdlp_core/` (`service.py` HTTP server/jobs/files, `formats.py` classification, `api.py` direct JNI bindings). `core/droidpy.toml` generates Kotlin `YtdlpCore` plus typed `YtdlpClient` (`*Async`/`*Await` wrappers) and Android extras helpers. The core serves metadata/status over HTTP; playback is local-file ExoPlayer, not HTTP streaming.
- Transport: Flutter talks to Python over `127.0.0.1:<ephemeral>` HTTP with a per-process Bearer token; `/health` is public. Dart sends explicit `Content-Length` because the Python server does not read chunked bodies. Typed extractor/host-ping calls bypass HTTP via JNI.
- Core process state is process-global: `MainActivity` keeps `corePort`/`coreToken` in a companion object and serializes startup on a static single-thread executor so Activity recreation reuses the running Python core. Do not move this to instance state. The player's ExoPlayer instance is similarly owned by `MainActivity` via `NativePlayerHost`; do not create per-screen players in Kotlin.
- The core's job flow intentionally calls yt-dlp info extraction twice (validate `format_id`, then download with that format) because reusing processed info applies the wrong default `requested_formats`. Do not "optimize" this away.
- Environment constraints are deliberate: no ffmpeg, no external JS runtimes (YouTube challenge solving disabled), no subprocesses, pure-Python `yt-dlp` + `certifi`. Video-only DASH streams are downloadable only through the Android `merge_media` host (MP4-compatible codecs; no conversion); jobs interrupted by process death are marked `interrupted` at next start, not resumed. State persists in `<data_dir>/jobs.json` and `library.json`; cookies live in `<data_dir>/cookies.txt`.
- `android/app/build.gradle.kts` requires `useLegacyPackaging = true` for droidpy's native Python modules and passes the AAR's extras manifests in with no per-app FileProvider.
