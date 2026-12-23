#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

# Builds the Flutter web client for the signal server to serve at "/":
#   open-remote signal -flutter-web-dir "$PWD/.build/web" …
set -euo pipefail
cd "$(dirname "$0")/.."
output="${1:-$PWD/.build/web}"
flutter="${FLUTTER:-flutter}"
[ -x .build/toolchains/flutter/bin/flutter ] && [ -z "${FLUTTER:-}" ] && flutter="$PWD/.build/toolchains/flutter/bin/flutter"
cd apps/openremote
"$flutter" build web --release --csp --no-web-resources-cdn \
  --dart-define=OPENREMOTE_SAME_ORIGIN=true --base-href / --output "$output"

# The icon tree shaker keeps fonts whole when no icon uses them. The app draws
# rounded symbols only. The CanvasKit symbol files are for debugging.
python3 - "$output" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1]); assets = root / 'assets'
unused = {'MaterialSymbolsOutlined.ttf', 'MaterialSymbolsSharp.ttf'}
manifest = assets / 'FontManifest.json'
fonts = json.loads(manifest.read_text())
kept = [f for f in fonts if not all(pathlib.PurePosixPath(x['asset']).name in unused for x in f['fonts'])]
assert any('MaterialSymbolsRounded' in f['family'] for f in kept)
manifest.write_text(json.dumps(kept))
for path in assets.rglob('MaterialSymbols*.ttf'):
    if path.name in unused:
        path.unlink()
for path in root.rglob('*.js.symbols'):
    path.unlink()
PY
