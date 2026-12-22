#!/usr/bin/env python3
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

"""Refresh checked-in notices from verified local SDK/module files, or check them."""
import argparse
from collections import defaultdict
import json
import os
import re
from pathlib import Path
import subprocess
import sys
from urllib.parse import urljoin, urlparse
from urllib.request import url2pathname

os.chdir(Path(__file__).resolve().parents[1])
assets = Path("apps/openremote/assets/legal")
windows = Path("packages/openremote_native/windows")


def read(path):
    return "\n".join(line.rstrip() for line in Path(path).read_text(encoding="utf-8").strip().splitlines())


def section(title, text):
    return f"{title}\n{'=' * len(title)}\n\n{text}"


def go_notices():
    # Deliberately include platform-specific dependencies and indirect requirements.
    env = json.loads(subprocess.check_output(["go", "env", "-json", "GOROOT", "GOMODCACHE"]))
    modules = json.loads(subprocess.check_output(["go", "mod", "edit", "-json"]))
    if modules.get("Replace"):
        sys.exit("Review replaced modules before generating notices")
    groups = defaultdict(list)
    groups[read(Path(env["GOROOT"]) / "LICENSE")].append("Go runtime and standard library")
    for mod in modules["Require"]:
        name, version = mod["Path"], mod["Version"]
        path = Path(env["GOMODCACHE"]) / f"{name}@{version}"
        license_path = next((path / n for n in ("LICENSE", "LICENSE.txt") if (path / n).is_file()), None)
        if not license_path:
            sys.exit(f"Missing license for {name}@{version}. Run go mod download and review.")
        labels = groups[read(license_path)]
        labels.append(f"{name} {version}")
        if name.startswith("github.com/pion/"):
            for file in path.rglob("*.go"):
                for line in file.read_bytes()[:512].decode(errors="ignore").splitlines():
                    if line.startswith("// SPDX-FileCopyrightText: ") and "Pion" in line:
                        credit = line.removeprefix("// ")
                        if credit not in labels:
                            labels.append(credit)
        for extra in ("NOTICE", "NOTICE.txt", "PATENTS"):
            if (path / extra).is_file():
                groups[read(path / extra)].append(f"{name} {extra}")
    groups[read("internal/agent/gcc/LICENSE")].append("Pion interceptor adaptations (internal/agent/gcc)")
    groups[read(windows / "vdd/LICENSE.txt")].append("Virtual Display Driver 25.7.23 (MttVDD)")
    # BSD-licensed Go code in Pion STUN and transport has per-file notices.
    groups[read(Path(env["GOROOT"]) / "LICENSE")].extend([
        "Pion STUN / transport, BSD portions",
        "Copyright (c) 2009, 2013 The Go Authors. All rights reserved.",
    ])
    return "\n\n".join(section("\n".join(sorted(names)), text)
                        for text, names in sorted(groups.items()))


def dart_inventory():
    app = Path("apps/openremote")
    lock = (app / "pubspec.lock").read_text()
    config = (app / ".dart_tool/package_config.json").resolve()
    if not config.exists():
        sys.exit("Run flutter pub get --enforce-lockfile in apps/openremote first.")
    packages = json.loads(config.read_bytes())["packages"]
    roots = {p["name"]: Path(url2pathname(urlparse(urljoin(config.as_uri(), p["rootUri"])).path))
             for p in packages}
    rows = ["# Dart packages", "",
            "Hosted dependencies from the application lockfile, including development tools.",
            "The Flutter license registry carries the package texts in the client.",
            "Review platform SDKs separately. See [THIRD_PARTY.md](../THIRD_PARTY.md).", "",
            "| Package | Locked version | Copyright or license heading |",
            "| --- | --- | --- |"]
    for name, block in re.findall(r"^  (\w+):\n((?:    .+\n)+)", lock, re.M):
        if "source: hosted" not in block:
            continue
        version = re.search(r'    version: "([^"]+)"', block)[1]
        folder = roots[name]
        if folder.name != f"{name}-{version}":
            sys.exit(f"Resolve locked version for {name}")
        text = read(folder / "LICENSE")
        credit = next((x for x in text.splitlines() if x.lower().startswith("copyright")
                       and any(c.isdigit() for c in x)), text.splitlines()[0])
        rows.append(f"| [{name}](https://pub.dev/packages/{name}/versions/{version}/license) "
                    f"| {version} | {credit} |")
    if len(rows) - 8 != lock.count("    source: hosted"):
        sys.exit("Incomplete Dart inventory")
    return "\n".join(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="refresh generated texts after review")
    args = parser.parse_args()
    cpal = read("LICENSE")
    notices = read("NOTICE") + "\n\n" + cpal
    go = go_notices()
    outputs = {
        Path("docs/dart-licenses.md"): dart_inventory(),
        Path("packages/openremote_native/LICENSE"): cpal,
        Path("cmd/open-remote/licenses.txt"): notices + "\n\n" + go,
        assets / "OpenRemote.txt": notices,
        assets / "Go.txt": go,
        assets / "NVIDIA-NVENC.txt": read(windows / "nvenc/LICENSE.txt"),
        assets / "AMD-AMF.txt": read(windows / "amf/LICENSE.txt"),
        assets / "xterm-css.txt": read("apps/openremote/assets/terminal/xterm.css").split("*/", 1)[0] + "*/",
    }
    stale = []
    for path, body in outputs.items():
        data = (body + "\n").encode()
        if not path.exists() or path.read_bytes().replace(b"\r\n", b"\n") != data:
            if args.write:
                path.write_bytes(data)
            else:
                stale.append(str(path))
    if stale:
        sys.exit("Stale license files: " + ", ".join(stale))
    print(f"Verified {len(outputs)} license bundles")


if __name__ == "__main__":
    main()
