#!/usr/bin/env python3
"""Install only this project's native messaging host for the current user."""
import argparse
import base64
import hashlib
import json
import os
import pathlib
import plistlib
import shutil
import tempfile
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
HOST = "com.ioant.clip.capture"
LEGACY_HOST = "com.ioant.note.capture"

def extension_id():
    manifest = json.loads((ROOT / "BrowserExtension/manifest.json").read_text())
    digest = hashlib.sha256(base64.b64decode(manifest["key"], validate=True)).hexdigest()[:32]
    return digest.translate(str.maketrans("0123456789abcdef", "abcdefghijklmnop"))

def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".ioant-clip-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as handle:
            json.dump(value, handle, indent=2)
            handle.write("\n")
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

def install(app, support, browsers=("Google/Chrome",), environment="development"):
    if environment not in ("development", "production"):
        raise ValueError("Invalid capture environment.")
    app = app.resolve(strict=True)
    with (app / "Contents/Info.plist").open("rb") as handle:
        info = plistlib.load(handle)
    expected = "com.ioant.clip" if environment == "production" else "com.ioant.clip.macos"
    if info.get("CFBundleIdentifier") != expected:
        raise ValueError("Not an ioant-Clip macOS application for the requested environment.")
    if environment == "production":
        if info.get("ClipCloudKitEnvironment") != "Production" or info.get("ClipCloudKitProduction") != "YES":
            raise ValueError("Expected Production app configuration.")
        # No entitlements or OS permissions are changed here.
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True, timeout=60)
        group = support.parent / "Group Containers/group.com.ioant.clip"
        if group.is_symlink() or not group.is_dir() or group.stat().st_uid != os.getuid():
            raise ValueError("Open the signed Production app first; App Group unavailable.")
    native = support / "ioant-Clip/NativeMessaging"
    native.mkdir(parents=True, exist_ok=True, mode=0o700)
    inbox = (support.parent / "Group Containers/group.com.ioant.clip/CaptureInbox-Production"
             if environment == "production" else support / "ioant-Note/CaptureInbox")
    inbox.mkdir(parents=True, exist_ok=True, mode=0o700)
    if inbox.is_symlink() or inbox.stat().st_uid != os.getuid() or inbox.stat().st_mode & 0o077:
        raise ValueError("Unsafe inbox permissions.")
    host = native / "host.py"
    fd, tmp = tempfile.mkstemp(prefix=".host-", dir=native)
    os.close(fd)
    try:
        shutil.copyfile(ROOT / "NativeMessaging/host.py", tmp)
        os.chmod(tmp, 0o700)
        os.replace(tmp, host)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    origins = ["chrome-extension://" + extension_id() + "/"]
    config = {"allowed_origins": origins, "app_path": str(app)}
    if environment == "production":
        config["environment"] = "production"
    atomic_json(native / "config.json", config)
    manifest = {"name": HOST, "description": "ioant-Clip local capture", "path": str(host), "type": "stdio", "allowed_origins": origins}
    for browser in browsers:
        atomic_json(support / browser / "NativeMessagingHosts" / (HOST + ".json"), manifest)
        # Older loaded extension still uses the old host name; same trusted
        # origin and same inbox, no retry across hosts that could duplicate captures.
        atomic_json(support / browser / "NativeMessagingHosts" / (LEGACY_HOST + ".json"),
                    dict(manifest, name=LEGACY_HOST))
    return extension_id()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, type=pathlib.Path)
    parser.add_argument("--browser", choices=["chrome", "edge", "both"], default="chrome")
    parser.add_argument("--environment", choices=["development", "production"], default="development",
                        help="Explicitly choose one host destination; production changes existing Clip host routing.")
    args = parser.parse_args()
    browsers = {"chrome": ("Google/Chrome",), "edge": ("Microsoft Edge",), "both": ("Google/Chrome", "Microsoft Edge")}[args.browser]
    os.umask(0o077)
    print("Installed ioant-Clip native host; extension ID:", install(args.app, pathlib.Path.home() / "Library/Application Support", browsers, args.environment))

if __name__ == "__main__":
    main()
