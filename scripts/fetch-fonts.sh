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
