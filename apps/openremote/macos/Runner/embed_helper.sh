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

# Builds the open-remote helper (Go: WebRTC transport for remote sessions) into
# the app as Contents/MacOS/open-remote. Without Go, copies .build/open-remote-darwin
# from the repository if present.
set -e
REPO="$SRCROOT/../../.."
OUT="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/open-remote"
# Build the separate socket-activated AWDL daemon alongside the transport.
AWDL="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/org.openremote.app.awdl"
mkdir -p "$(dirname "$AWDL")"
set --
for arch in ${ARCHS:-$(uname -m)}; do
  set -- "$@" -arch "$arch"
done
xcrun --sdk macosx clang "$@" -mmacosx-version-min="${MACOSX_DEPLOYMENT_TARGET:-12.0}" \
  -Os -Wall -Wextra -Werror "$SRCROOT/Runner/awdl_helper.c" -o "$AWDL"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$AWDL"

GO="$(command -v go || true)"
for candidate in /opt/homebrew/bin/go /usr/local/go/bin/go /usr/local/bin/go "$HOME/OpenRemote-Tools/go/bin/go"; do
  if [ -z "$GO" ] && [ -x "$candidate" ]; then GO="$candidate"; fi
done
mkdir -p "$(dirname "$OUT")"
if [ -n "$GO" ]; then
  parts=""
  for arch in ${ARCHS:-arm64}; do
    goarch="$arch"
    [ "$arch" = "x86_64" ] && goarch="amd64"
    (cd "$REPO" && env -u http_proxy -u https_proxy -u all_proxy -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
      CGO_ENABLED=1 CC="$(xcrun --sdk macosx -f clang)" GOOS=darwin GOARCH="$goarch" "$GO" build -trimpath -ldflags="-s -w" \
      -o "$DERIVED_FILE_DIR/open-remote-$arch" ./cmd/open-remote)
    parts="$parts $DERIVED_FILE_DIR/open-remote-$arch"
  done
  lipo -create $parts -output "$OUT"
elif [ -f "$REPO/.build/open-remote-darwin" ]; then
  cp "$REPO/.build/open-remote-darwin" "$OUT"
else
  echo "warning: Go not found and no .build/open-remote-darwin: remote sessions are unavailable"
  exit 0
fi
chmod 755 "$OUT"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$OUT"
