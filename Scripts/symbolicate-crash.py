#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Add file and line numbers to the LeanMac frames of a macOS .ips crash report.

Usage: Scripts/symbolicate-crash.py VERSION CRASH.ips [--dsym PATH]

VERSION is the version that crashed (the report's "Source version"). Without --dsym the script
downloads LeanMac-VERSION.dSYM.zip from the GitHub release with `gh`. PATH may be that zip, a
.dSYM bundle or the DWARF file inside it. Releases have a dSYM from 1.7.0 on.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile
import zipfile

APP_IMAGE = "LeanMac"


def load_ips(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    header, _, body = text.partition("\n")
    try:
        return json.loads(header), json.loads(body)
    except json.JSONDecodeError:
        sys.exit(f"{path} is not a .ips crash report (header line followed by a JSON body).")


def dwarf_file(path, workdir):
    if path.endswith(".zip"):
        with zipfile.ZipFile(path) as z:
            z.extractall(workdir)
        bundles = [d for d in os.listdir(workdir) if d.endswith(".dSYM")]
        if not bundles:
            sys.exit(f"No .dSYM bundle inside {path}.")
        path = os.path.join(workdir, bundles[0])
    if path.endswith(".dSYM"):
        path = os.path.join(path, "Contents", "Resources", "DWARF", APP_IMAGE)
    if not os.path.isfile(path):
        sys.exit(f"DWARF file not found: {path}")
    return path


def download_dsym(version, workdir):
    name = f"LeanMac-{version}.dSYM.zip"
    result = subprocess.run(["gh", "release", "download", f"v{version}", "--repo", "johnnychungg/LeanMac",
                             "--pattern", name, "--dir", workdir], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"Could not download {name} (releases before 1.7.0 have none): {result.stderr.strip()}")
    return os.path.join(workdir, name)


def dsym_uuids(dwarf):
    out = subprocess.run(["dwarfdump", "--uuid", dwarf], capture_output=True, text=True, check=True).stdout
    return {line.split()[1].upper() for line in out.splitlines() if line.startswith("UUID:")}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("version")
    parser.add_argument("ips")
    parser.add_argument("--dsym")
    args = parser.parse_args()

    header, body = load_ips(args.ips)
    images = body.get("usedImages", [])
    app = [i for i, image in enumerate(images) if image.get("name") == APP_IMAGE]
    if not app:
        sys.exit("The report has no LeanMac image; nothing to symbolicate.")
    app_index = app[0]
    app_image = images[app_index]
    crashed_version = header.get("app_version")
    if crashed_version and crashed_version != args.version:
        print(f"warning: the report says it crashed in {crashed_version}, not {args.version}.", file=sys.stderr)

    with tempfile.TemporaryDirectory() as workdir:
        dwarf = dwarf_file(args.dsym or download_dsym(args.version, workdir), workdir)
        uuid = str(app_image.get("uuid", "")).upper()
        if uuid not in dsym_uuids(dwarf):
            sys.exit(f"The dSYM does not match the crashed binary (UUID {uuid}). Use the dSYM of the version that crashed.")

        base = int(app_image["base"])
        faulting = body.get("faultingThread", 0)
        threads = body.get("threads", [])
        order = [faulting] + [i for i in range(len(threads)) if i != faulting]
        print(f"# {header.get('name', APP_IMAGE)} {crashed_version or args.version}, "
              f"{body.get('exception', {}).get('type', 'unknown exception')}")
        for index in order:
            if index >= len(threads):
                continue
            frames = threads[index].get("frames", [])
            ours = [f for f in frames if f.get("imageIndex") == app_index]
            if not ours:
                continue
            addresses = [hex(base + int(f["imageOffset"])) for f in ours]
            out = subprocess.run(["atos", "-o", dwarf, "-arch", body.get("cpuType", "arm64").lower().replace("arm-64", "arm64"),
                                  "-l", hex(base)] + addresses, capture_output=True, text=True, check=True).stdout.splitlines()
            resolved = iter(out)
            label = "crashed" if index == faulting else "thread"
            print(f"\n## Thread {index} ({label}) {threads[index].get('name', '')}".rstrip())
            for number, frame in enumerate(frames):
                image = images[frame["imageIndex"]].get("name", "?") if frame.get("imageIndex", -1) < len(images) else "?"
                where = next(resolved, "?") if frame.get("imageIndex") == app_index else frame.get("symbol", "")
                print(f"{number:3} {image:24} {where}")


if __name__ == "__main__":
    main()
