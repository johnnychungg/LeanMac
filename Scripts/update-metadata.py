#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Verify release metadata and prepare the one-time GitHub Pages migration feed."""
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


def validate(manifest, signature, work):
    if manifest.stat().st_size > 64 * 1024:
        raise ValueError("Manifest exceeds the app's size limit")
    if signature.stat().st_size > 1024:
        raise ValueError("Signature exceeds the app's size limit")
    payload = manifest.read_bytes()
    encoded_signature = signature.read_bytes().strip()
    config = (ROOT / "Sources/LeanDomain/Update/UpdateManifest.swift").read_text()
    key = re.search(r'publicKeyBase64 = "([A-Za-z0-9+/=]+)"', config)
    if not key:
        raise ValueError("The app has no pinned public key")
    public = work / "public.der"
    public.write_bytes(bytes.fromhex("302a300506032b6570032100") + base64.b64decode(key[1], validate=True))
    raw_signature = work / "signature.bin"
    raw_signature.write_bytes(base64.b64decode(encoded_signature, validate=True))
    openssl = next((p for p in ("/opt/homebrew/bin/openssl", "/usr/local/bin/openssl") if Path(p).is_file()), "openssl")
    subprocess.run([openssl, "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                    "-inkey", public, "-sigfile", raw_signature, "-in", manifest], check=True)
    result = json.loads(payload)
    version = result["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Expected a stable release version")
    if result["url"] not in [f"https://github.com/{REPO}/releases/download/v{version}/LeanMac-{version}.{extension}" for extension in ("zip", "dmg")]:
        raise ValueError("Manifest download URL does not match the release")
    if type(result.get("build")) is not int or result["build"] < 1:
        raise ValueError("Invalid manifest build")
    if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", result["minimumSystemVersion"]):
        raise ValueError("Invalid minimum system version")
    if result.get("notesURL") != f"https://github.com/{REPO}/releases/tag/v{version}":
        raise ValueError("Manifest notes URL does not match the release")
    if not re.fullmatch(r"[a-f0-9]{64}", result["sha256"]):
        raise ValueError("Invalid manifest checksum")
    return payload, encoded_signature, result


def verify_archive(archive, manifest):
    if archive.stat().st_size > 100 * 1024 * 1024:
        raise ValueError("ZIP exceeds the app's size limit")
    if hashlib.sha256(archive.read_bytes()).hexdigest() != manifest["sha256"]:
        raise ValueError("ZIP does not match the signed manifest")


def download_asset(url, destination, max_bytes):
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-time", "90",
                    "--max-filesize", str(max_bytes), "-o", destination, url], check=True)


def prepare_bridge(tag, output, work):
    with (ROOT / "App/Bundle/Info.plist").open("rb") as plist:
        bundle = plistlib.load(plist)
    version = bundle["CFBundleShortVersionString"]
    if (not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or
            tuple(map(int, version.split("."))) <= (1, 2, 6)):
        raise ValueError("The migration release must be newer than 1.2.6")
    if tag != f"v{version}":
        raise ValueError(f"The migration tag must match the app on main (v{version})")
    release = json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/releases/latest"]))
    if release["tag_name"] != tag or release["draft"] or release["prerelease"]:
        raise ValueError(f"GitHub Latest must be the published stable release {tag} from main")
    assets = {asset["name"]: asset for asset in release["assets"] if asset["state"] == "uploaded"}
    base_url = f"https://github.com/{REPO}/releases/download/{tag}"
    for name in (f"LeanMac-{version}.zip", f"LeanMac-{version}.dmg", "update.json", "update.json.sig"):
        if assets.get(name, {}).get("browser_download_url") != f"{base_url}/{name}":
            raise ValueError(f"The published release is missing {name}")

    metadata = work / "update.json"
    signature = work / "update.json.sig"
    download_asset(f"{base_url}/update.json", metadata, 64 * 1024)
    download_asset(f"{base_url}/update.json.sig", signature, 1024)
    payload, encoded_signature, manifest = validate(metadata, signature, work)
    if manifest["version"] != version or str(manifest["build"]) != str(bundle["CFBundleVersion"]):
        raise ValueError("Signed version and build do not match the app on main")

    archive = work / "release.zip"
    download_asset(manifest["url"], archive, 100 * 1024 * 1024)
    verify_archive(archive, manifest)
    output.mkdir()
    (output / "stable.json").write_text(json.dumps({
        "manifest": base64.b64encode(payload).decode("ascii"),
        "signature": encoded_signature.decode("ascii"),
    }, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Prepared verified migration feed for {version}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    verify = commands.add_parser("verify", help="Verify a signed manifest and its ZIP")
    verify.add_argument("manifest", type=Path)
    verify.add_argument("signature", type=Path)
    verify.add_argument("archive", type=Path)
    bridge = commands.add_parser("bridge", help="Prepare the migration feed from GitHub Latest on main")
    bridge.add_argument("tag")
    bridge.add_argument("output", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="leanmac-update-") as directory:
        work = Path(directory)
        if args.command == "verify":
            _, _, manifest = validate(args.manifest, args.signature, work)
            verify_archive(args.archive, manifest)
        else:
            prepare_bridge(args.tag, args.output, work)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Update metadata: {error}")
