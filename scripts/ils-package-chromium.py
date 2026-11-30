#!/usr/bin/env python3
"""Build a self-contained Chromium extension ZIP + optional native-host bridge.

The ZIP is for Chrome/Edge "Load unpacked" after extraction, NOT a signed CRX,
a Chrome Web Store upload, or permission to install on a user's browser.
No existing browser profile, user data, host registration or App is touched.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXT = ROOT / "BrowserExtension"
ALLOWED_SUFFIXES = {".json", ".html", ".css", ".js", ".png"}
BUNDLE_SUBFOLDERS = {"Background", "CaptureEngine", "Icons", "Popup", "_locales"}
SOURCE_FILES = (
    ROOT / "scripts/install_native_host.py",
    ROOT / "NativeMessaging/host.py",
    EXT / "manifest.json",
)
HELP = """ioant-Clip Chromium extension (Chrome / Edge)

1. First install the bundled ioant-Clip-macOS.app into /Applications.
   Safari users: enable the bundled Clip Safari Web Extension in Safari Settings.
2. Extract ioant-Clip-Chromium-Extension.zip to a permanent directory.
   Chrome: chrome://extensions; Edge: edge://extensions.
   Enable Developer mode, choose Load unpacked, and select the extracted
   folder containing manifest.json. This ZIP is NOT a signed .crx or
   Chrome Web Store auto-updating extension.
3. To enable one-click capture into the Clip desktop app, run the optional
   local Native Messaging host installer in a Terminal:
   python3 "Chrome/Bridge/scripts/install_native_host.py" \\
      --app "/Applications/ioant-Clip-macOS.app" --browser both
   This installer writes *current-user* native messaging entries only.
   It is NEVER run by ILS, nor by the DMG or Chrome ZIP itself.
4. Open the extension popup to verify the connection. If disconnected,
   confirm that Clip.app still exists at the installer-provided path.
   The extension requires the native bridge for direct capture into Clip.

The Chromium extension ID derives from the unchanged public manifest "key".
Do not remove/regenerate that key: it preserves the local bridge allowlist.
No Apple Developer signing, Chrome Web Store publishing, or automatic browser
installation is performed here.
"""


def fail(message: str) -> None:
    raise RuntimeError(message)


def validate() -> tuple[str, list[Path]]:
    manifest = json.loads((EXT / "manifest.json").read_text(encoding="utf-8"))
    if manifest.get("manifest_version") != 3:
        fail("Chrome manifest must remain v3")
    if "nativeMessaging" not in manifest.get("permissions", []):
        fail("Chrome manifest no longer declares nativeMessaging")
    if not isinstance(manifest.get("key"), str) or not manifest["key"]:
        fail("Chromium public manifest key is required for stable extension ID")
    if not isinstance(manifest.get("version"), str) or not manifest["version"]:
        fail("Chromium manifest version is missing")
    for field in ("default_popup",):
        file = manifest.get("action", {}).get(field, "")
        if not isinstance(file, str) or not (EXT / file).is_file():
            fail("Chrome popup resource is missing")

    worker = manifest.get("background", {}).get("service_worker")
    if worker != "Background/connection.js" or not (EXT / worker).is_file() or "alarms" not in manifest["permissions"]:
        fail("Chrome connection worker missing")

    # The generated page-capture bundle must be the committed one.
    subprocess.run([sys.executable, str(ROOT / "scripts/build_capture_bundle.py"), "--check"],
                   cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable, str(ROOT / "scripts/test_extension_icons.py")],
                   cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    for file in SOURCE_FILES:
        if not file.is_file() or file.is_symlink():
            fail("Native Messaging bridge source missing or unsafe")

    files: list[Path] = [EXT / "manifest.json"]
    for name in sorted(BUNDLE_SUBFOLDERS):
        directory = EXT / name
        if not directory.is_dir() or directory.is_symlink():
            fail("Missing Chromium resource directory " + name)
        for path in sorted(directory.rglob("*")):
            if path.is_symlink():
                fail("Symlink not permitted in Chromium package: " + str(path))
            if not path.is_file():
                continue
            if path.suffix.lower() not in ALLOWED_SUFFIXES:
                fail("Unapproved Chromium file type: " + str(path))
            files.append(path)
    if len(files) < 14:
        fail("Unexpectedly incomplete Chromium extension source")

    import base64
    raw = base64.b64decode(manifest["key"], validate=True)
    digest = hashlib.sha256(raw).hexdigest()[:32]
    extension_id = digest.translate(str.maketrans("0123456789abcdef", "abcdefghijklmnop"))
    if len(extension_id) != 32:
        fail("Unexpected Chrome extension ID")
    return extension_id, files


def build(destination: Path) -> tuple[Path, str]:
    extension_id, files = validate()
    if not destination.is_dir() or destination.is_symlink():
        fail("Destination must be an existing ordinary directory")
    chrome = destination / "Chrome"
    if chrome.exists() or chrome.is_symlink():
        fail("Refusing to overwrite an existing Chrome packaging directory")
    chrome.mkdir(mode=0o700)
    archive = chrome / "ioant-Clip-Chromium-Extension.zip"
    # ZipInfo with fixed mtime and Unix permissions allows reproducible hashes.
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=9) as zipped:
        for file in files:
            relative = file.relative_to(EXT).as_posix()
            entry = zipfile.ZipInfo(relative, date_time=(2026, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            zipped.writestr(entry, file.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(archive) as zipped:
        if zipped.testzip() is not None:
            fail("Corrupt Chromium extension ZIP")
        if set(zipped.namelist()) != set(p.relative_to(EXT).as_posix() for p in files):
            fail("Chromium ZIP is missing content")
        pkg = json.loads(zipped.read("manifest.json"))
        if pkg["key"] != json.loads((EXT / "manifest.json").read_text())["key"]:
            fail("Chrome extension ID key changed in artifact")

    # A portable, optional bridge installer next to the ZIP. This preserves
    # the existing install_native_host.py ROOT-based paths and origin allowlist.
    bridge = chrome / "Bridge"
    for source in SOURCE_FILES:
        relative = source.relative_to(ROOT)
        target = bridge / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
    (chrome / "README.txt").write_text(HELP, encoding="utf-8")
    print("CLIP_CHROMIUM_PACKAGE_PASS id=" + extension_id +
          " files=" + str(len(files)) + " archive=" + str(archive))
    return archive, extension_id


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--destination", required=True, type=Path,
                        help="existing staging directory (Chrome/ must not exist)")
    args = parser.parse_args()
    build(args.destination)
