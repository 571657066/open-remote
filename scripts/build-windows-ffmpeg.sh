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

# Builds the FFmpeg that Windows uses for hardware H.264 and H.265 encoding:
# avcodec and avutil with only AMF, NVENC and Quick Sync, as LGPL 2.1+ DLLs.
#
#   scripts/build-windows-ffmpeg.sh <llvm-mingw directory> <work directory>
#
# Writes <work directory>/ffmpeg-windows.zip with bin/, include/ and licenses/.
# Nothing is installed outside the work directory. Needs curl, git, cmake, make.
set -eu
toolchain=$(cd "$1" && pwd)
mkdir -p "$2"
work=$(cd "$2" && pwd)
repo=$(cd "$(dirname "$0")/.." && pwd)
case "$toolchain$work" in *' '*) echo "Use paths without spaces" >&2; exit 1 ;; esac

ffmpeg=8.1.4
ffmpeg_sha256=8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac
amf=1.4.36
amf_sha256=ec07ee21b820a73f5bae224e92fd3c492f52732d4885f0637f48189afdd87564
# 11.1 works with NVIDIA drivers from 471.41 on; later headers need newer ones.
nvenc=n11.1.5.3
nvenc_commit=43d91706e097565f57b311e567f0219838bcc2f6
vpl=v2.17.0
vpl_commit=d77f9195cf495b937631607333288fd917ae8939

triple=x86_64-w64-mingw32
PATH="$toolchain/bin:$PATH"
TMPDIR="$work/tmp"
export PATH TMPDIR
mkdir -p "$work/downloads" "$TMPDIR"
cd "$work"
rm -rf src prefix vpl-build install out
mkdir -p src prefix/include out/bin out/licenses

fetch() {
  [ -f "downloads/$2" ] || curl -fsSL -o "downloads/$2" "$1"
  echo "$3  downloads/$2" | shasum -a 256 -c - >/dev/null || { echo "Checksum differs: $2" >&2; exit 1; }
}
checkout() {
  git -c advice.detachedHead=false clone -q --depth 1 -b "$2" "$1" "src/$3"
  [ "$(git -C "src/$3" rev-parse HEAD)" = "$4" ] || { echo "Commit differs: $3" >&2; exit 1; }
}
fetch "https://ffmpeg.org/releases/ffmpeg-$ffmpeg.tar.xz" "ffmpeg-$ffmpeg.tar.xz" $ffmpeg_sha256
fetch "https://github.com/GPUOpen-LibrariesAndSDKs/AMF/releases/download/v$amf/AMF-headers-v$amf.tar.gz" \
  "AMF-headers-v$amf.tar.gz" $amf_sha256
checkout https://github.com/FFmpeg/nv-codec-headers.git $nvenc nvenc $nvenc_commit
checkout https://github.com/intel/libvpl.git $vpl vpl $vpl_commit
tar -xf "downloads/ffmpeg-$ffmpeg.tar.xz" -C src
mkdir src/amf
tar -xf "downloads/AMF-headers-v$amf.tar.gz" -C src/amf
ln -s "$work/src/amf/amf-headers-v$amf/AMF" prefix/include/AMF
patch -s -p1 -d "src/ffmpeg-$ffmpeg" < "$repo/scripts/windows-ffmpeg.patch"
# As fixed upstream after v2.17.0: only old MSVC lacks these functions.
sed -i.orig 's/^#if _MSC_VER < 1400/#if defined(_MSC_VER) \&\& _MSC_VER < 1400/' src/vpl/libvpl/src/windows/mfx_dispatcher_defs.h

make -s -C src/nvenc PREFIX="$work/prefix" install >/dev/null
cmake -S src/vpl -B vpl-build -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=AMD64 \
  -DCMAKE_C_COMPILER=$triple-clang -DCMAKE_CXX_COMPILER=$triple-clang++ -DCMAKE_RC_COMPILER=$triple-windres \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF -DINSTALL_EXAMPLES=OFF \
  -DCMAKE_INSTALL_PREFIX="$work/prefix" > vpl.log
cmake --build vpl-build -j4 >> vpl.log
cmake --install vpl-build >> vpl.log

# Answers for the two packages configure asks about. The C++ runtime that the
# Intel dispatcher needs goes into the DLL.
cat > prefix/pkg-config <<EOF
#!/bin/sh
case " \$* " in *" --version "*) echo 2.0; exit ;; esac
for word; do
  case "\$word" in
    *ffnvcodec*) package=ffnvcodec version=${nvenc#n} ;;
    *vpl*) package=vpl version=${vpl#v} ;;
    --*) action=\$word ;;
  esac
done
[ -n "\${package-}" ] || exit 1
# configure passes "name >= version" as one word; nvenc needs the right range.
case " \$* " in *ffnvcodec*12.*) case "\$*" in *"< 12.0"*) ;; *) exit 1 ;; esac ;; esac
case "\$action-\$package" in
  --cflags-vpl) echo "-I$work/prefix/include/vpl" ;;
  --cflags-*) echo "-I$work/prefix/include" ;;
  --libs-vpl) echo "$work/prefix/lib/libvpl.a -lole32 -luuid -lgdi32 -ladvapi32 -lshlwapi $toolchain/$triple/lib/libc++.a $toolchain/$triple/lib/libunwind.a" ;;
  --modversion-*) echo "\$version" ;;
esac
EOF
chmod +x prefix/pkg-config

# The DLLs carry this command line: relative paths keep the build machine out.
cd "src/ffmpeg-$ffmpeg"
./configure --prefix=../../install --arch=x86_64 --target-os=mingw32 --enable-cross-compile \
  --cross-prefix=$triple- --cc=$triple-clang --cxx=$triple-clang++ --pkg-config=../../prefix/pkg-config \
  --disable-everything --disable-autodetect --disable-network --disable-gpl --disable-nonfree --enable-shared --disable-static \
  --disable-programs --disable-doc --disable-debug --disable-x86asm --enable-small \
  --disable-avformat --disable-avfilter --disable-avdevice --disable-swscale --disable-swresample \
  --enable-d3d11va --enable-amf --enable-ffnvcodec --enable-nvenc --enable-libvpl \
  --enable-parser=h264,hevc --enable-encoder=h264_amf,h264_nvenc,h264_qsv,hevc_amf,hevc_nvenc,hevc_qsv \
  --extra-cflags=-I../../prefix/include --extra-ldflags=-Wl,--no-insert-timestamp > "$work/configure.log"
grep -q '^License: LGPL version 2.1 or later' "$work/configure.log"
make -j4 > "$work/make.log" 2>&1
make install-headers >> "$work/make.log" 2>&1
cd "$work"
for library in avcodec avutil; do
  for dll in "src/ffmpeg-$ffmpeg/lib$library/$library"-*.dll; do
    $triple-strip -o "out/bin/$(basename "$dll")" "$dll"
  done
done
cp -R install/include out/include
cp "src/ffmpeg-$ffmpeg/COPYING.LGPLv2.1" "src/ffmpeg-$ffmpeg/LICENSE.md" out/licenses/
cp "$repo/scripts/windows-ffmpeg.patch" out/licenses/ffmpeg-changes.patch
cp src/vpl/LICENSE out/licenses/libvpl-MIT.txt
sed -n '/^ \*/p;/\*\//q' src/nvenc/include/ffnvcodec/nvEncodeAPI.h > out/licenses/nv-codec-headers-MIT.txt
sed '/^$/q' "src/amf/amf-headers-v$amf/AMF/core/Version.h" > out/licenses/AMF-headers-MIT.txt
cp "$toolchain/LICENSE.TXT" out/licenses/llvm-runtime.txt
cp "$toolchain/$triple/share/mingw32/COPYING.MinGW-w64-runtime.txt" out/licenses/mingw-w64-runtime.txt
cat > out/licenses/README.txt <<EOF
FFmpeg $ffmpeg (LGPL 2.1 or later), changed by ffmpeg-changes.patch and built with
scripts/build-windows-ffmpeg.sh. Source: https://ffmpeg.org/releases/ffmpeg-$ffmpeg.tar.xz
sha256 $ffmpeg_sha256
Contains libvpl $vpl (MIT). Built with nv-codec-headers $nvenc (MIT), AMF headers $amf (MIT)
and the LLVM and mingw-w64 runtimes.
EOF
rm -f ffmpeg-windows.zip
# Fixed member timestamps keep the archive reproducible, too.
TZ=UTC find out -type f -exec touch -t 200001010000 {} +
export TZ=UTC
(cd out && find . -type f | LC_ALL=C sort | zip -q -9 -X "$work/ffmpeg-windows.zip" -@)
ls -l out/bin
