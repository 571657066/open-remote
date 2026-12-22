#!/bin/sh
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

# Builds the LGPL FFmpeg shared libraries that the Linux host uses for video
# encoding and scaling: avcodec, avutil and swscale with VAAPI (H.264/HEVC),
# NVENC (H.264) and libopenh264 (BSD software H.264 fallback).
#
#   scripts/build-linux-ffmpeg.sh <work directory>
#
# Writes <work directory>/ffmpeg-linux-amd64.tar.gz with lib/, include/ and
# licenses/. Nothing is installed outside the work directory.
# Needs: curl, git, make, gcc, g++, pkg-config, libva-dev, libdrm-dev
#        (optional: nasm for x86 SIMD, patchelf for $ORIGIN RUNPATH).
set -eu
if [ "$#" -ne 1 ]; then
  echo "usage: $0 <work directory>" >&2
  exit 2
fi
mkdir -p "$1"
work=$(cd "$1" && pwd)
repo=$(cd "$(dirname "$0")/.." && pwd)
case "$work" in *' '*) echo "Use paths without spaces" >&2; exit 1 ;; esac

ffmpeg=8.1.4
ffmpeg_sha256=8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac
# 11.1 works with NVIDIA drivers from 470.57 on; later headers need newer ones.
nvenc=n11.1.5.3
nvenc_commit=43d91706e097565f57b311e567f0219838bcc2f6
openh264=v2.6.0
openh264_commit=652bdb7719f30b52b08e506645a7322ff1b2cc6f

jobs=$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)
TMPDIR="$work/tmp"
export TMPDIR
mkdir -p "$work/downloads" "$TMPDIR"
cd "$work"
rm -rf src prefix install out
mkdir -p src prefix/include prefix/lib/pkgconfig out/lib out/licenses

check_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "$1" "$2" | sha256sum -c - >/dev/null
  else
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c - >/dev/null
  fi
}

fetch() {
  [ -f "downloads/$2" ] || curl -fsSL -o "downloads/$2" "$1"
  check_sha256 "$3" "downloads/$2" || { echo "Checksum differs: $2" >&2; exit 1; }
}

checkout() {
  git -c advice.detachedHead=false clone -q --depth 1 -b "$2" "$1" "src/$3"
  [ "$(git -C "src/$3" rev-parse HEAD)" = "$4" ] || { echo "Commit differs: $3" >&2; exit 1; }
}

for pkg in libva libva-drm libdrm; do
  if ! pkg-config --exists "$pkg"; then
    echo "Missing system development package: $pkg (install libva-dev libdrm-dev)" >&2
    exit 1
  fi
done

fetch "https://ffmpeg.org/releases/ffmpeg-$ffmpeg.tar.xz" "ffmpeg-$ffmpeg.tar.xz" "$ffmpeg_sha256"
checkout https://github.com/FFmpeg/nv-codec-headers.git "$nvenc" nvenc "$nvenc_commit"
checkout https://github.com/cisco/openh264.git "$openh264" openh264 "$openh264_commit"

tar -xf "downloads/ffmpeg-$ffmpeg.tar.xz" -C src
# Reuse the NVENC bitrate-reconfig patch so bitrate changes do not force IDRs.
patch -s -p1 -d "src/ffmpeg-$ffmpeg" < "$repo/scripts/windows-ffmpeg.patch"

make -s -C src/nvenc PREFIX="$work/prefix" install >/dev/null

openh264_asm=Yes
ffmpeg_asm=--enable-x86asm
if ! command -v nasm >/dev/null 2>&1; then
  openh264_asm=No
  ffmpeg_asm=--disable-x86asm
fi

make -s -C src/openh264 -j"$jobs" \
  PREFIX="$work/prefix" BUILDTYPE=Release USE_ASM="$openh264_asm" \
  install-shared > "$work/openh264.log" 2>&1

export PKG_CONFIG_PATH="$work/prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

cd "src/ffmpeg-$ffmpeg"
./configure \
  --prefix=../../install \
  --disable-everything --disable-autodetect --disable-network \
  --disable-gpl --disable-nonfree \
  --enable-shared --disable-static \
  --disable-programs --disable-doc --disable-debug --enable-small \
  "$ffmpeg_asm" \
  --disable-avformat --disable-avfilter --disable-avdevice --disable-swresample \
  --enable-swscale \
  --enable-vaapi --enable-libdrm --enable-ffnvcodec --enable-nvenc --enable-libopenh264 \
  --enable-decoder=h264,hevc --enable-hwaccel=h264_vaapi,hevc_vaapi \
  --enable-parser=h264,hevc \
  --enable-encoder=h264_vaapi,h264_nvenc,hevc_vaapi,libopenh264 \
  --extra-cflags="-I$work/prefix/include" \
  --extra-ldflags="-L$work/prefix/lib" > "$work/configure.log" 2>&1

grep -q '^License: LGPL version 2.1 or later' "$work/configure.log" || {
  echo "FFmpeg license check failed (not LGPL 2.1+)" >&2
  exit 1
}
for encoder in h264_vaapi h264_nvenc hevc_vaapi libopenh264; do
  grep -q "$encoder" "$work/configure.log" || {
    echo "Expected encoder missing from FFmpeg configure: $encoder" >&2
    exit 1
  }
done
if grep -q 'libx264' "$work/configure.log"; then
  echo "Refusing GPL libx264 in LGPL FFmpeg build" >&2
  exit 1
fi
grep -qE '^#define (HAVE|CONFIG)_VAAPI_DRM 1' config.h || {
  echo "VAAPI DRM support missing (check libva-drm)" >&2
  exit 1
}

make -j"$jobs" > "$work/make.log" 2>&1
make install-libs install-headers >> "$work/make.log" 2>&1
cd "$work"

for pattern in 'libavutil.so*' 'libavcodec.so*' 'libswscale.so*'; do
  for path in install/lib/$pattern; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    cp -a "$path" out/lib/
  done
done
for path in prefix/lib/libopenh264.so*; do
  [ -e "$path" ] || [ -L "$path" ] || continue
  cp -a "$path" out/lib/
done

for lib in out/lib/*.so*; do
  [ -f "$lib" ] && [ ! -L "$lib" ] || continue
  strip --strip-unneeded "$lib" 2>/dev/null || true
  if command -v patchelf >/dev/null 2>&1; then
    patchelf --set-rpath '$ORIGIN' "$lib" 2>/dev/null || true
  fi
done

if command -v ldd >/dev/null 2>&1; then
  if LD_LIBRARY_PATH="$work/out/lib" ldd out/lib/libavcodec.so 2>&1 | grep -qi 'x264'; then
    echo "Refusing build that links libx264" >&2
    exit 1
  fi
fi

cp -R install/include out/include
cp "src/ffmpeg-$ffmpeg/COPYING.LGPLv2.1" "src/ffmpeg-$ffmpeg/LICENSE.md" out/licenses/
cp "$repo/scripts/windows-ffmpeg.patch" out/licenses/ffmpeg-changes.patch
sed -n '/^ \*/p;/\*\//q' src/nvenc/include/ffnvcodec/nvEncodeAPI.h > out/licenses/nv-codec-headers-MIT.txt
cp src/openh264/LICENSE out/licenses/openh264-BSD.txt
cat > out/licenses/README.txt <<EOF
FFmpeg $ffmpeg (LGPL 2.1 or later), changed by ffmpeg-changes.patch and built with
scripts/build-linux-ffmpeg.sh. Source: https://ffmpeg.org/releases/ffmpeg-$ffmpeg.tar.xz
sha256 $ffmpeg_sha256
Dynamically links OpenH264 $openh264 (BSD-2-Clause) and system libva/libva-drm (MIT).
Built with nv-codec-headers $nvenc (MIT). No GPL or non-free codecs (no libx264).
EOF

rm -f ffmpeg-linux-amd64.tar.gz
tar -C out -czf "$work/ffmpeg-linux-amd64.tar.gz" .
ls -lh out/lib
