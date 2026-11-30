#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Validate a signed LeanMac feed, attach it to notes or prepare it for Pages."""
import argparse
import base64
import hashlib
import json
import plistlib
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "johnnychungg/LeanMac"
BRIDGE_VERSION = "1.2.2"
BRIDGE_BUILD = 12
LEGACY_ASSETS = ("update.json", "update.json.sig")
MARKER = "leanmac-signed-update-v1"
COMMENT = re.compile(r"<!-- " + MARKER + r" ([A-Za-z0-9+/=]+) -->")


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
    if type(result.get("build")) is not int or result["build"] < 1:
        raise ValueError("Invalid manifest build")
    if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", result["minimumSystemVersion"]):
        raise ValueError("Invalid minimum system version")
    if result.get("notesURL") != f"https://github.com/{REPO}/releases/tag/v{version}":
        raise ValueError("Manifest notes URL does not match the release")
    if not re.fullmatch(r"[a-f0-9]{64}", result["sha256"]):
        raise ValueError("Invalid manifest checksum")
    return raw, result


def attach(feed, notes, output, work):
    raw, _ = validate(feed, work)
    text = notes.read_text()
    comment = f"<!-- {MARKER} {base64.b64encode(raw).decode('ascii')} -->"
    if MARKER in text:
        matches = COMMENT.findall(text)
        if len(matches) != 1 or text.count(MARKER) != 1 or comment not in text:
            raise ValueError("Release notes already contain a different or invalid feed")
        output.write_text(text)
    else:
        output.write_text(text.rstrip() + "\n\n" + comment + "\n")


def download(url, destination, max_size):
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-time", "90",
                    "--max-filesize", str(max_size), "-o", destination, url], check=True)


def read_bridge_assets(work):
    assets = {}
    for name in LEGACY_ASSETS:
        asset = work / name
        download(f"https://github.com/{REPO}/releases/download/v{BRIDGE_VERSION}/{name}", asset, 64 * 1024)
        assets[name] = asset.read_bytes()
    envelope = work / "bridge.json"
    envelope.write_text(json.dumps({
        "manifest": base64.b64encode(assets["update.json"]).decode("ascii"),
        "signature": assets["update.json.sig"].decode("ascii"),
    }))
    _, manifest = validate(envelope, work)
    if (manifest["version"], manifest["build"]) != (BRIDGE_VERSION, BRIDGE_BUILD):
        raise ValueError("The legacy assets must offer the signed 1.2.2 bridge")
    return assets


def prepare(output, work):
    with (ROOT / "App/Bundle/Info.plist").open("rb") as plist:
        bundle = plistlib.load(plist)
    version = bundle["CFBundleShortVersionString"]
    if (not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or
            tuple(map(int, version.split("."))) <= tuple(map(int, BRIDGE_VERSION.split(".")))):
        raise ValueError("Pages release must be newer than the 1.2.2 bridge")
    tag = f"v{version}"
    release = json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/releases/latest"]))
    if release["tag_name"] != tag or release["draft"] or release["prerelease"]:
        raise ValueError(f"GitHub Latest must be the published stable release {tag} from main")
    body = release["body"] or ""
    matches = COMMENT.findall(body)
    if len(matches) != 1 or body.count(MARKER) != 1:
        raise ValueError(f"Expected one signed update comment on {tag}")
    feed = work / "stable.json"
    feed.write_bytes(base64.b64decode(matches[0], validate=True))
    raw, manifest = validate(feed, work)
    if manifest["version"] != version or str(manifest["build"]) != str(bundle["CFBundleVersion"]):
        raise ValueError("Signed version and build do not match the app on main")
    assets = {asset["name"]: asset for asset in release["assets"] if asset["state"] == "uploaded"}
    for name, data in read_bridge_assets(work).items():
        expected = "sha256:" + hashlib.sha256(data).hexdigest()
        if assets.get(name, {}).get("digest") != expected:
            raise ValueError(f"Latest must carry an unchanged copy of the bridge asset {name}")
    zip_asset = assets.get(f"LeanMac-{version}.zip", {})
    dmg_asset = assets.get(f"LeanMac-{version}.dmg", {})
    if (zip_asset.get("browser_download_url") != manifest["url"] or
            dmg_asset.get("browser_download_url") != f"https://github.com/{REPO}/releases/download/v{version}/LeanMac-{version}.dmg"):
        raise ValueError("The published release is missing the expected DMG or ZIP")
    archive = work / "release.zip"
    download(manifest["url"], archive, 100 * 1024 * 1024)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != manifest["sha256"]:
        raise ValueError("Published ZIP does not match the signed manifest")
    output.mkdir()
    (output / "stable.json").write_bytes(raw)
    print(f"Prepared verified update feed for {version}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    verify = commands.add_parser("verify", help="Verify a local signed feed")
    verify.add_argument("feed", type=Path)
    notes = commands.add_parser("notes", help="Append a verified feed to release notes")
    notes.add_argument("feed", type=Path)
    notes.add_argument("notes", type=Path)
    notes.add_argument("output", type=Path)
    bridge = commands.add_parser("bridge", help="Copy the verified 1.2.2 metadata for legacy updaters")
    bridge.add_argument("output", type=Path)
    pages = commands.add_parser("pages", help="Prepare the signed release matching the app version on main")
    pages.add_argument("output", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="leanmac-feed-") as directory:
        work = Path(directory)
        if args.command == "verify":
            validate(args.feed, work)
        elif args.command == "notes":
            attach(args.feed, args.notes, args.output, work)
        elif args.command == "bridge":
            assets = read_bridge_assets(work)
            args.output.mkdir(parents=True, exist_ok=True)
            for name, data in assets.items():
                (args.output / name).write_bytes(data)
        else:
            prepare(args.output, work)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Update feed: {error}")
