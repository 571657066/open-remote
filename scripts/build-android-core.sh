#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

# Builds the in-process Go viewer JNI shared library (libopenremote_viewer_core.so)
# for Android ABIs into packages/openremote_native/android/src/main/jniLibs/.
#
# Usage:
#   ./scripts/build-android-core.sh              # builds arm64-v8a + x86_64
#   ./scripts/build-android-core.sh arm64-v8a    # builds arm64-v8a only
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/packages/openremote_native/android/src/main/jniLibs"
API="${OPENREMOTE_ANDROID_API:-24}"

find_ndk() {
  if [[ -n "${ANDROID_NDK_HOME:-}" && -d "$ANDROID_NDK_HOME" ]]; then
    echo "$ANDROID_NDK_HOME"
    return
  fi
  local candidates=(
    "$ROOT/.build/toolchains/android-sdk-openremote/ndk"
    "${ANDROID_HOME:-}/ndk"
    "${ANDROID_SDK_ROOT:-}/ndk"
    "$HOME/Library/Android/sdk/ndk"
  )
  for base in "${candidates[@]}"; do
    if [[ -d "$base" ]]; then
      local latest
      latest="$(ls -1 "$base" | sort -V | tail -n 1)"
      if [[ -n "$latest" && -d "$base/$latest" ]]; then
        echo "$base/$latest"
        return
      fi
    fi
  done
  echo "Android NDK not found. Set ANDROID_NDK_HOME or install NDK under .build/toolchains/android-sdk-openremote/ndk." >&2
  exit 1
}

NDK="$(find_ndk)"
HOST_TAG="$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
if [[ -d "$NDK/toolchains/llvm/prebuilt/darwin-x86_64" && ! -d "$NDK/toolchains/llvm/prebuilt/$HOST_TAG" ]]; then
  HOST_TAG="darwin-x86_64"
fi
LLVM_BIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"

build_abi() {
  local abi="$1"
  local goarch="$2"
  local cc="$3"
  local dir="$OUT/$abi"
  mkdir -p "$dir"
  echo "Building libopenremote_viewer_core.so ($abi / API $API)..."
  (
    cd "$ROOT"
    CGO_ENABLED=1 \
    GOOS=android \
    GOARCH="$goarch" \
    CC="$LLVM_BIN/$cc" \
    CGO_LDFLAGS="-Wl,-z,max-page-size=16384" \
    go build -buildmode=c-shared -trimpath -ldflags="-checklinkname=0" -o "$dir/libopenremote_viewer_core.so" ./cmd/openremote-mobile
  )
  rm -f "$dir/libopenremote_viewer_core.h"
}

if [[ "$#" -gt 0 ]]; then
  ABIS=("$@")
else
  ABIS=("arm64-v8a" "x86_64")
fi

for abi in "${ABIS[@]}"; do
  case "$abi" in
    arm64-v8a) build_abi "arm64-v8a" "arm64" "aarch64-linux-android${API}-clang" ;;
    x86_64)    build_abi "x86_64"    "amd64" "x86_64-linux-android${API}-clang" ;;
    armeabi-v7a) build_abi "armeabi-v7a" "arm" "armv7a-linux-androideabi${API}-clang" ;;
    *) echo "Unsupported ABI: $abi" >&2; exit 1 ;;
  esac
done

echo "Built Android viewer libraries in $OUT"
