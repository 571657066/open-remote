#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

# Download HarmonyOS Sans SC from Huawei and install the weights the UI uses
# into packages/openremote_ui/assets/fonts/. The fonts are not tracked in git
# (about 8 MB per weight); run this once after cloning, before any
# `flutter build` / `flutter run` / `flutter test`.
#
# HarmonyOS Sans is free for commercial use under the HarmonyOS Sans Fonts
# License Agreement: https://developer.huawei.com/consumer/cn/design/resource/
set -euo pipefail

URL="https://developer.huawei.com/images/download/next/HarmonyOS-Sans-v3.zip"
ZIP_SHA256="475613cc1f99205a4371493ddb9cdf88446e01d09561fd01ffdec2dc406e8d18"
WEIGHTS=(Regular Medium Semibold Bold)

cd "$(dirname "$0")/.."
dest="packages/openremote_ui/assets/fonts"
mkdir -p "$dest"

missing=0
for w in "${WEIGHTS[@]}"; do
  [ -s "$dest/HarmonyOS_SansSC_$w.ttf" ] || missing=1
done
if [ "$missing" = 0 ]; then
  echo "fonts already present in $dest"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "downloading $URL"
curl -fL --retry 3 -o "$tmp/fonts.zip" "$URL"
actual="$(shasum -a 256 "$tmp/fonts.zip" | cut -d' ' -f1)"
if [ "$actual" != "$ZIP_SHA256" ]; then
  echo "checksum mismatch: got $actual, expected $ZIP_SHA256" >&2
  echo "Huawei may have published a new version; check it and update ZIP_SHA256." >&2
  exit 1
fi

for w in "${WEIGHTS[@]}"; do
  unzip -p "$tmp/fonts.zip" "HarmonyOS Sans/HarmonyOS_SansSC/HarmonyOS_SansSC_$w.ttf" > "$dest/HarmonyOS_SansSC_$w.ttf"
done
echo "installed ${#WEIGHTS[@]} weights into $dest"
