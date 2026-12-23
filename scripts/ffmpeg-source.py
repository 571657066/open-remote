#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

"""Create the FFmpeg source sidecar for distribution alongside matching binaries."""
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
import tarfile
from urllib.request import urlopen
from zipfile import ZIP_DEFLATED, ZipFile

root = Path(__file__).resolve().parents[1]
scripts = [root / f"scripts/build-{platform}-ffmpeg.sh" for platform in ("windows", "linux")]
patch = root / "scripts/windows-ffmpeg.patch"


def pins(script):
    text = script.read_text()
    return (re.search(r"^ffmpeg=([0-9.]+)$", text, re.M)[1],
            re.search(r"^ffmpeg_sha256=([a-f0-9]{64})$", text, re.M)[1])


def main():
    version, digest = pins(scripts[0])
    if pins(scripts[1]) != (version, digest):
        raise SystemExit("Platform FFmpeg pins differ. Build separate source packages.")
    name = f"ffmpeg-{version}"
    archive = name + ".tar.xz"
    with urlopen("https://ffmpeg.org/releases/" + archive, timeout=60) as response:
        data = response.read()
    if sha256(data).hexdigest() != digest:
        raise SystemExit("FFmpeg SHA-256 mismatch")
    # Check the exact patch against upstream without unpacking the archive to disk.
    with tarfile.open(fileobj=BytesIO(data), mode="r:xz") as source:
        license_text = source.extractfile(name + "/COPYING.LGPLv2.1").read()
        changes = patch.read_bytes().split(b"--- a/")[1:]
        if not changes:
            raise SystemExit("Missing FFmpeg changes")
        for change in changes:
            path = change.splitlines()[0].decode()
            original = source.extractfile(name + "/" + path).read()
            lines = original.splitlines()
            hunks = re.split(rb"^@@ -([0-9]+)(?:,[0-9]+)? \+[^@]+@@[^\n]*\n", change, flags=re.M)
            if len(hunks) == 1:
                raise SystemExit(f"No patch hunks for {path}")
            for line, hunk in zip(hunks[1::2], hunks[2::2]):
                old = [x[1:] for x in hunk.splitlines() if x.startswith((b" ", b"-"))]
                pos = int(line) - 1
                if lines[pos:pos + len(old)] != old:
                    raise SystemExit(f"Patch context differs at {path}:{pos + 1}")
    out = root / ".build" / (name + "-source.zip")
    out.parent.mkdir(exist_ok=True)
    with ZipFile(out, "w", ZIP_DEFLATED) as bundle:
        bundle.writestr(archive, data, compress_type=0)
        bundle.writestr("COPYING.LGPLv2.1", license_text)
        for path in [*scripts, patch, root / "LICENSE", root / "NOTICE"]:
            bundle.write(path, str(path.relative_to(root)))
        bundle.writestr("README.txt", f"""FFmpeg {version} / LGPL-2.1-or-later
{archive} SHA-256 {digest}
OpenRemote changes (2026-12-10) in scripts/windows-ffmpeg.patch adjust
live bitrate updates in nvenc.c and qsvenc.c. This patch is under the
same LGPL terms as FFmpeg. See COPYING.LGPLv2.1. LICENSE and NOTICE
apply to the OpenRemote build scripts only.

Run the applicable script from this directory with a new work path.
Copy {archive} into WORK/downloads/ to use the included source.
The scripts apply the patch automatically. They contain the exact configure
options and pinned URLs for external headers and libraries. Network access
and the platform build tools described at the top of each script are needed.
  sh scripts/build-windows-ffmpeg.sh LLVM_MINGW WORK
  sh scripts/build-linux-ffmpeg.sh WORK
""")
    with ZipFile(out) as result:
        if result.testzip() or sha256(result.read(archive)).hexdigest() != digest:
            raise SystemExit("Invalid FFmpeg source bundle")
    print(out.name, sha256(out.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
