#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Validate a signed LeanMac feed and publish it to the dedicated GitHub branch."""
import argparse
import base64
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "johnnychungg/LeanMac"
REMOTE = f"git@github.com:{REPO}.git"
REF = "refs/heads/update-feed"


def git(*args, input=None):
    return subprocess.check_output(["git", *args], input=input, cwd=ROOT).decode().strip()


def validate(feed, work):
    raw = feed.read_bytes()
    if len(raw) > 96 * 1024:
        raise ValueError("Feed exceeds the app's size limit")
    envelope = json.loads(raw)
    manifest = base64.b64decode(envelope["manifest"], validate=True)
    if len(manifest) > 64 * 1024:
        raise ValueError("Manifest exceeds the app's size limit")
    config = (ROOT / "Sources/LeanDomain/Update/UpdateManifest.swift").read_text()
    key = re.search(r'publicKeyBase64 = "([A-Za-z0-9+/=]+)"', config)
    if not key:
        raise ValueError("The app has no pinned public key")
    public = work / "public.der"
    public.write_bytes(bytes.fromhex("302a300506032b6570032100") + base64.b64decode(key[1], validate=True))
    signature = work / "signature"
    signature.write_bytes(base64.b64decode(envelope["signature"], validate=True))
    payload = work / "manifest"
    payload.write_bytes(manifest)
    openssl = next((p for p in ("/opt/homebrew/bin/openssl", "/usr/local/bin/openssl") if Path(p).is_file()), "openssl")
    subprocess.run([openssl, "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                    "-inkey", public, "-sigfile", signature, "-in", payload], check=True)
    result = json.loads(manifest)
    version = result["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Expected a stable release version")
    if result["url"] != f"https://github.com/{REPO}/releases/download/v{version}/LeanMac-{version}.zip":
        raise ValueError("Manifest ZIP URL does not match the release")
    if not re.fullmatch(r"[a-f0-9]{64}", result["sha256"]):
        raise ValueError("Invalid manifest checksum")
    return raw, result


def publish(raw, manifest, work):
    version = manifest["version"]
    latest = subprocess.check_output(["gh", "api", f"repos/{REPO}/releases/latest", "--jq", ".tag_name"]).decode().strip()
    if latest != f"v{version}":
        raise ValueError(f"Publish v{version} as the latest stable release before publishing its feed")
    archive = work / "release.zip"
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-time", "90",
                    "--max-filesize", str(100 * 1024 * 1024), "-o", archive, manifest["url"]], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != manifest["sha256"]:
        raise ValueError("Published ZIP does not match the signed manifest")
    parent = []
    if git("ls-remote", REMOTE, REF):
        git("fetch", "--no-tags", REMOTE, REF)
        tip = git("rev-parse", "FETCH_HEAD")
        parent = ["-p", tip]
        if git("show", f"{tip}:stable.json") == raw.decode().strip():
            print(f"Update feed already points to {version}.")
            return
    blob = git("hash-object", "-w", "--stdin", input=raw)
    tree = git("mktree", input=f"100644 blob {blob}\tstable.json\n".encode())
    commit = git("commit-tree", tree, *parent, "-m", f"Publish update feed for LeanMac {version}")
    git("push", REMOTE, f"{commit}:{REF}")
    print(f"Published update-feed/stable.json for {version}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("feed", type=Path)
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="leanmac-feed-") as directory:
        work = Path(directory)
        raw, manifest = validate(args.feed, work)
        if not args.verify_only:
            publish(raw, manifest, work)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Update feed: {error}")
