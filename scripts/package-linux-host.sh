#!/usr/bin/env bash
# SPDX-License-Identifier: CPAL-1.0
# OpenRemote original portions only. See THIRD_PARTY.md.
# The contents of this file are subject to the Common Public Attribution License Version
# 1.0 (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
# License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
# been added to cover use of software over a computer network and provide for limited
# attribution for the Original Developer. In addition, Exhibit A has been modified to be
# consistent with Exhibit B.
# Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
# WARRANTY OF ANY KIND, either express or implied. See the License for the specific
# language governing rights and limitations under the License.
# The Original Code is OpenRemote (original portions only).
# The Original Developer is not the Initial Developer and is __________. If left blank,
# the Original Developer is the Initial Developer.
# The Initial Developer of the Original Code is pepedd864. All portions of the code
# written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
# Contributor ______________________.

set -euo pipefail

# Build and package Open Remote Linux Host (amd64) into .tar.gz and .deb.
#
# Expected inputs (overridable via environment variables):
#   VERSION      Package version (default: 0.1.0+<short-git-sha>)
#   FFMPEG_DIR   Built LGPL FFmpeg prefix from scripts/build-linux-ffmpeg.sh
#                (contains lib/, include/, licenses/).
#   OUT_DIR      Output directory (default: .build/linux-host-dist)
#   SKIP_BUILD   Set to 1 to reuse prebuilt BIN_PATH and WORKER_PATH.
#
# Must be executed on Linux x86_64 unless SKIP_BUILD=1 with prebuilt binaries.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SHORT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo dev)"
VERSION="${VERSION:-0.1.0}"
DEB_VERSION="${DEB_VERSION:-${VERSION}~git.${SHORT_SHA}}"
FFMPEG_DIR="${FFMPEG_DIR:-$ROOT/.build/linux-ffmpeg/out}"
OUT_DIR="${OUT_DIR:-$ROOT/.build/linux-host-dist}"
BUILD_DIR="$OUT_DIR/work"
SKIP_BUILD="${SKIP_BUILD:-0}"

BIN_PATH="${BIN_PATH:-$BUILD_DIR/open-remote}"
WORKER_PATH="${WORKER_PATH:-$BUILD_DIR/open-remote-linux-worker}"

mkdir -p "$OUT_DIR" "$BUILD_DIR"

if [ ! -d "$FFMPEG_DIR/lib" ] || [ ! -d "$FFMPEG_DIR/include" ]; then
  echo "FFMPEG_DIR is missing lib/ or include/: $FFMPEG_DIR" >&2
  echo "Build it first with: scripts/build-linux-ffmpeg.sh $FFMPEG_DIR" >&2
  exit 1
fi

if [ "$SKIP_BUILD" != "1" ]; then
  if [ "$(uname -s)" != "Linux" ]; then
    echo "Native Linux build required (or set SKIP_BUILD=1 with prebuilt binaries)." >&2
    exit 1
  fi
  echo "==> Building Go binary (open-remote, linux/amd64, CGO_ENABLED=0)"
  (
    cd "$ROOT"
    CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$BIN_PATH" ./cmd/open-remote
  )

  echo "==> Building C++20 X11 worker (open-remote-linux-worker)"
  cmake -S "$ROOT/packages/openremote_native/linux" \
        -B "$BUILD_DIR/cmake-worker" \
        -DCMAKE_BUILD_TYPE=Release \
        -DOPENREMOTE_FFMPEG_SDK="$FFMPEG_DIR"
  cmake --build "$BUILD_DIR/cmake-worker" --parallel
  ctest --test-dir "$BUILD_DIR/cmake-worker" --output-on-failure
  cp "$BUILD_DIR/cmake-worker/open-remote-linux-worker" "$WORKER_PATH"
fi

# Verify no accidental GPL libx264 or libpulse linkage.
if command -v ldd >/dev/null 2>&1 && [ "$(uname -s)" = "Linux" ]; then
  if ldd "$WORKER_PATH" "$FFMPEG_DIR"/lib/libavcodec.so* 2>/dev/null | grep -Eqi 'libx264|libpulse'; then
    echo "ERROR: Forbidden GPL/LGPL-pulse linkage detected (libx264 or libpulse)!" >&2
    exit 1
  fi
fi

if [ "${BUILD_ONLY:-0}" = 1 ]; then exit 0; fi

# 1. Build portable .tar.gz bundle
TAR_NAME="open-remote-linux-host-${VERSION}-linux-amd64"
STAGE="$BUILD_DIR/$TAR_NAME"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/lib/ffmpeg/lib" "$STAGE/licenses"

install -m 0755 "$BIN_PATH" "$STAGE/bin/open-remote"
install -m 0755 "$WORKER_PATH" "$STAGE/lib/open-remote-linux-worker"
cp -a "$FFMPEG_DIR/lib/." "$STAGE/lib/ffmpeg/lib/"
if [ -d "$FFMPEG_DIR/licenses" ]; then
  cp -a "$FFMPEG_DIR/licenses/." "$STAGE/licenses/"
fi
install -m 0755 "$ROOT/deploy/linux/install.sh" "$STAGE/install.sh"
install -m 0644 "$ROOT/deploy/linux/open-remote-host.service" "$STAGE/open-remote-host.service"
install -m 0644 "$ROOT/deploy/linux/THIRD_PARTY_LICENSES.txt" "$STAGE/THIRD_PARTY_LICENSES.txt"

TAR_OUT="$OUT_DIR/${TAR_NAME}.tar.gz"
tar -C "$BUILD_DIR" -czf "$TAR_OUT" "$TAR_NAME"
echo "==> Wrote $TAR_OUT"

# 2. Build .deb package when dpkg-deb is available
if command -v dpkg-deb >/dev/null 2>&1; then
  DEB_ROOT="$BUILD_DIR/deb-pkg"
  rm -rf "$DEB_ROOT"
  mkdir -p \
    "$DEB_ROOT/DEBIAN" \
    "$DEB_ROOT/usr/bin" \
    "$DEB_ROOT/usr/lib/open-remote/ffmpeg/lib" \
    "$DEB_ROOT/usr/lib/systemd/user" \
    "$DEB_ROOT/usr/share/doc/open-remote-linux-host/licenses"

  install -m 0755 "$BIN_PATH" "$DEB_ROOT/usr/bin/open-remote"
  install -m 0755 "$WORKER_PATH" "$DEB_ROOT/usr/lib/open-remote/open-remote-linux-worker"
  cp -a "$FFMPEG_DIR/lib/." "$DEB_ROOT/usr/lib/open-remote/ffmpeg/lib/"
  if [ -d "$FFMPEG_DIR/licenses" ]; then
    cp -a "$FFMPEG_DIR/licenses/." "$DEB_ROOT/usr/share/doc/open-remote-linux-host/licenses/"
  fi
  install -m 0644 "$ROOT/deploy/linux/open-remote-host.service" "$DEB_ROOT/usr/lib/systemd/user/open-remote-host.service"
  install -m 0644 "$ROOT/deploy/linux/THIRD_PARTY_LICENSES.txt" "$DEB_ROOT/usr/share/doc/open-remote-linux-host/THIRD_PARTY_LICENSES.txt"

  cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: open-remote-linux-host
Version: ${DEB_VERSION}
Section: net
Priority: optional
Architecture: amd64
Maintainer: Open Remote Maintainers <maintainers@openremote.local>
Depends: libc6, libstdc++6, libx11-6, libxext6, libxdamage1, libxrandr2, libxtst6, libxfixes3, zlib1g, libopus0, pulseaudio-utils | pipewire-bin
Recommends: libva2, libva-drm2, libdrm2
Description: Open Remote Linux Host (Ubuntu 24.04 / X11)
 Remote desktop, file transfer, PTY terminal, clipboard, audio, and port
 forwarding host daemon for Linux X11 sessions. Bundles LGPL FFmpeg shared
 libraries with VAAPI, NVENC, and OpenH264 software encoding fallback.
EOF

  cat > "$DEB_ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
echo "Open Remote Linux Host installed."
echo "Run as your desktop user:"
echo "  open-remote host login -server <URL> -user <EMAIL>"
echo "  systemctl --user daemon-reload"
echo "  systemctl --user enable --now open-remote-host.service"
EOF
  chmod 0755 "$DEB_ROOT/DEBIAN/postinst"

  DEB_OUT="$OUT_DIR/open-remote-linux-host_${DEB_VERSION}_amd64.deb"
  dpkg-deb --root-owner-group --build "$DEB_ROOT" "$DEB_OUT"
  echo "==> Wrote $DEB_OUT"
else
  echo "dpkg-deb not found; skipped .deb generation (tar.gz built)."
fi
