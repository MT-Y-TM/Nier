#!/usr/bin/env bash
# Build the embedded mihomo Go core as an Android shared library (Linux/macOS).
# Output: android/app/src/main/jniLibs/<abi>/libniercore.so
#
# Usage:
#   bash tool/build_core.sh
#   bash tool/build_core.sh armv7
#   NO_STRIP=1 bash tool/build_core.sh arm64
#
# Requirements: Go 1.24+, Android NDK 28.2 (ANDROID_SDK_ROOT or ANDROID_HOME).
set -euo pipefail

ABI="${1:-${ABI:-arm64}}"
NDK_VERSION="${NDK_VERSION:-28.2.13676358}"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GO_SOURCE="$PROJECT_ROOT/android/app/src/main/golang"
JNI_LIBS="$PROJECT_ROOT/android/app/src/main/jniLibs"

case "$(uname -s)" in
  Linux) HOST_TAG="linux-x86_64" ;;
  Darwin)
    if [ "$(uname -m)" = "arm64" ]; then
      HOST_TAG="darwin-arm64"
    else
      HOST_TAG="darwin-x86_64"
    fi
    ;;
  *)
    echo "Unsupported host: $(uname -s)" >&2
    exit 1
    ;;
esac

NDK_BIN="$SDK_ROOT/ndk/$NDK_VERSION/toolchains/llvm/prebuilt/$HOST_TAG/bin"
if [ ! -d "$NDK_BIN" ]; then
  echo "NDK toolchain not found: $NDK_BIN" >&2
  exit 1
fi

case "$ABI" in
  arm64 | arm64-v8a)
    GOARCH=arm64
    JNI_NAME=arm64-v8a
    TRIPLE=aarch64-linux-android21
    ;;
  armv7 | armeabi-v7a)
    GOARCH=arm
    JNI_NAME=armeabi-v7a
    TRIPLE=armv7a-linux-androideabi21
    ;;
  amd64 | x86_64)
    GOARCH=amd64
    JNI_NAME=x86_64
    TRIPLE=x86_64-linux-android21
    ;;
  x86)
    GOARCH=386
    JNI_NAME=x86
    TRIPLE=i686-linux-android21
    ;;
  *)
    echo "Unsupported abi: $ABI" >&2
    exit 1
    ;;
esac

LDFLAGS="-s -w"
if [ "${NO_STRIP:-0}" = "1" ]; then
  LDFLAGS=""
fi

OUT_DIR="$JNI_LIBS/$JNI_NAME"
OUT="$OUT_DIR/libniercore.so"
mkdir -p "$OUT_DIR"

echo ">>> building mihomo core for $ABI (GOARCH=$GOARCH)"
(
  cd "$GO_SOURCE"
  if [ -n "$LDFLAGS" ]; then
    GOOS=android \
      CGO_ENABLED=1 \
      GOARCH="$GOARCH" \
      CC="$NDK_BIN/$TRIPLE-clang" \
      CXX="$NDK_BIN/$TRIPLE-clang++" \
      go build -buildmode=c-shared -tags "foss with_gvisor cmfa" \
      -ldflags "$LDFLAGS" -trimpath -o "$OUT" .
  else
    GOOS=android \
      CGO_ENABLED=1 \
      GOARCH="$GOARCH" \
      CC="$NDK_BIN/$TRIPLE-clang" \
      CXX="$NDK_BIN/$TRIPLE-clang++" \
      go build -buildmode=c-shared -tags "foss with_gvisor cmfa" \
      -trimpath -o "$OUT" .
  fi
)

if [ ! -f "$OUT" ]; then
  echo "output not found: $OUT" >&2
  exit 1
fi

# go build -buildmode=c-shared also emits a C header next to the library;
# the app does not consume it, so keep jniLibs clean.
rm -f "$OUT_DIR/libniercore.h"

ls -lh "$OUT"
