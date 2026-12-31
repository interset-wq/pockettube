#!/usr/bin/env bash
# Builds the ytdlp_core AAR with droidpy and then the PocketTube APK for a
# single ABI (one ABI per build, as required for low-memory machines).
#
# Usage: scripts/build-android.sh [arm64|x86_64]
#
# droidpy is resolved from:
#   1. DROIDPY_ROOT (path to a droidpy checkout), if set;
#   2. the active Python environment (`pip install droidpy==1.0.0`);
#   3. a sibling checkout at ../pymobile or ../droidpy.
set -euo pipefail

TARGET="${1:-arm64}"
case "$TARGET" in
  arm64|arm64-v8a)
    ABI="arm64-v8a"
    FLUTTER_PLATFORM="android-arm64"
    ;;
  x86_64|x64)
    ABI="x86_64"
    FLUTTER_PLATFORM="android-x64"
    ;;
  *)
    echo "Unsupported target '$TARGET'. Use arm64 or x86_64." >&2
    exit 2
    ;;
esac

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="$APP_DIR/core"
PYTHON_BIN="${PYTHON_BIN:-python3}"

if [ -n "${DROIDPY_ROOT:-}" ]; then
  export PYTHONPATH="$DROIDPY_ROOT${PYTHONPATH:+:$PYTHONPATH}"
elif ! "$PYTHON_BIN" -c "import droidpy" >/dev/null 2>&1; then
  for candidate in "$APP_DIR/../pymobile" "$APP_DIR/../droidpy"; do
    if [ -f "$candidate/droidpy/__init__.py" ]; then
      export PYTHONPATH="$candidate${PYTHONPATH:+:$PYTHONPATH}"
      break
    fi
  done
fi
if ! "$PYTHON_BIN" -m droidpy --help >/dev/null 2>&1; then
  echo "error: droidpy is not importable; set DROIDPY_ROOT or run 'pip install droidpy==1.0.0'" >&2
  exit 1
fi

echo "==> Building ytdlp_core AAR for $ABI"
"$PYTHON_BIN" -m droidpy bind -p "$CORE_DIR" --abis "$ABI"

echo "==> Copying AAR into the Flutter app"
mkdir -p "$APP_DIR/android/app/libs"
cp "$CORE_DIR/dist/ytdlp_core-0.1.0-android.aar" "$APP_DIR/android/app/libs/"

echo "==> Building PocketTube APK for $FLUTTER_PLATFORM"
cd "$APP_DIR"
flutter pub get
flutter build apk --release --target-platform "$FLUTTER_PLATFORM"

APK="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
echo "APK: $APK"

mkdir -p "$APP_DIR/dist"
cp "$APK" "$APP_DIR/dist/app-release.apk"
"$PYTHON_BIN" -m droidpy checksums \
  "$CORE_DIR/dist/ytdlp_core-0.1.0-android.aar" \
  "$APP_DIR/dist/app-release.apk" \
  -o "$APP_DIR/dist/SHA256SUMS"
echo "Checksums: $APP_DIR/dist/SHA256SUMS"
