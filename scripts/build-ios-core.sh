#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

# Builds the in-process Go viewer static library as an XCFramework for
# packages/openremote_native/ios/openremote_native/OpenRemoteViewerCore.xcframework.
#
# Usage:
#   ./scripts/build-ios-core.sh                  # builds ios-arm64 + ios-arm64-simulator
#   ./scripts/build-ios-core.sh --simulator-only # builds ios-arm64-simulator only (faster)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/packages/openremote_native/ios/openremote_native/OpenRemoteViewerCore.xcframework"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SIM_ONLY=0
if [[ "${1:-}" == "--simulator-only" ]]; then
  SIM_ONLY=1
fi

IOS_MIN="${OPENREMOTE_IOS_MIN:-15.0}"

mkdir -p "$WORK/headers"
cat > "$WORK/headers/openremote_viewer_core.h" <<'EOF'
#ifndef OPENREMOTE_VIEWER_CORE_H
#define OPENREMOTE_VIEWER_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*openremote_frame_cb)(uintptr_t ctx, uint8_t kind, const uint8_t *data, int32_t length);

extern void openremote_log_start(const char *dir);
extern int64_t openremote_viewer_start(const char *origin, const char *codecs, openremote_frame_cb cb, uintptr_t ctx);
extern int32_t openremote_viewer_send(int64_t id, const uint8_t *data, int32_t length);
extern void openremote_viewer_stop(int64_t id);

#ifdef __cplusplus
}
#endif

#endif
EOF

cat > "$WORK/headers/module.modulemap" <<'EOF'
module OpenRemoteViewerCore {
    header "openremote_viewer_core.h"
    export *
}
EOF

build_slice() {
  local sdk="$1"
  local arch="$2"
  local target="$3"
  local out_file="$4"
  local sdk_path
  sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
  local clang_bin
  clang_bin="$(xcrun --sdk "$sdk" --find clang)"
  mkdir -p "$(dirname "$out_file")"
  echo "Building OpenRemoteViewerCore ($sdk / $arch / $target)..."
  (
    cd "$ROOT"
    CGO_ENABLED=1 \
    GOOS=ios \
    GOARCH="$arch" \
    CC="$clang_bin" \
    CGO_CFLAGS="-isysroot $sdk_path -target $target -fembed-bitcode=off" \
    CGO_LDFLAGS="-isysroot $sdk_path -target $target" \
    go build -buildmode=c-archive -trimpath -o "$out_file" ./cmd/openremote-mobile
  )
}

ARGS=()

build_slice "iphonesimulator" "arm64" "arm64-apple-ios${IOS_MIN}-simulator" "$WORK/sim-arm64/libopenremote_viewer_core.a"
build_slice "iphonesimulator" "amd64" "x86_64-apple-ios${IOS_MIN}-simulator" "$WORK/sim-x86_64/libopenremote_viewer_core.a"
mkdir -p "$WORK/sim"
lipo -create "$WORK/sim-arm64/libopenremote_viewer_core.a" "$WORK/sim-x86_64/libopenremote_viewer_core.a" -output "$WORK/sim/libopenremote_viewer_core.a"
ARGS+=(-library "$WORK/sim/libopenremote_viewer_core.a" -headers "$WORK/headers")

if [[ "$SIM_ONLY" -eq 0 ]]; then
  build_slice "iphoneos" "arm64" "arm64-apple-ios${IOS_MIN}" "$WORK/ios/libopenremote_viewer_core.a"
  ARGS+=(-library "$WORK/ios/libopenremote_viewer_core.a" -headers "$WORK/headers")
fi

rm -rf "$OUT"
xcodebuild -create-xcframework "${ARGS[@]}" -output "$OUT"
echo "Created $OUT"
