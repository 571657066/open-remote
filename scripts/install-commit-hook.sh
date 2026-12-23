#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

set -eu
cd "$(git rev-parse --show-toplevel)"
if git config --get core.hooksPath >/dev/null; then
  echo 'Custom core.hooksPath detected. Call .githooks/commit-msg "$1" from your existing commit-msg hook.' >&2
  exit 1
fi
src=.githooks/commit-msg
dst=$(git rev-parse --git-path hooks/commit-msg)
mkdir -p "$(dirname "$dst")"
if [ -e "$dst" ] || [ -L "$dst" ]; then
  if [ -L "$dst" ] || ! cmp -s "$src" "$dst"; then
    echo 'Existing commit-msg preserved. Review it and chain .githooks/commit-msg "$1" manually.' >&2
    exit 1
  fi
else
  (set -C; cat "$src" > "$dst")
fi
chmod +x "$dst"
printf 'Installed %s\n' "$dst"
