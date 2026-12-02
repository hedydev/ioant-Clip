#!/usr/bin/env python3
"""In-place refresh of only the two owner-designated Clip development simulators."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import argparse
from simulator_frontend import show_device

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path("/Volumes/LunaDrive/DeveloperCache")
base = CACHE / "projects/ioant-clip/DerivedData" if CACHE.is_dir() and os.access(CACHE, os.W_OK) else ROOT / "DerivedData"
app = base / "CloudKitCaptureExtensions/SimulatorResponsiveLibrary/Build/Products/Debug-iphonesimulator/ioant-Clip-iOS.app"
BUNDLE = "com.ioant.clip.ios"
DEVICES = (
    ("iPhone", "614FDA13-6198-452B-A6B2-94AA5591B30A"),
    ("iPad", "9709BD89-EB86-4F23-9776-1040742D0CFC"),
)

def sim(*args, timeout=30, check=True):
    return subprocess.run(["/usr/bin/xcrun", "simctl", *args], capture_output=True, text=True, timeout=timeout, check=check)

def info(path):
    return plistlib.loads((path / "Info.plist").read_bytes())

def check_daily(path):
    meta = info(path)
    assert meta.get("CFBundleIdentifier") == BUNDLE
    assert meta.get("ClipCloudKitDevelopment") == "YES"
    assert meta.get("ClipCloudKitEnvironment") == "Development"
    assert meta.get("ClipCloudKitSmoke") == "NO" and meta.get("ClipCloudKitUIReview") == "NO"
    assert "iPhoneSimulator" in meta.get("CFBundleSupportedPlatforms", [])
    return meta

def digest(path):
    return hashlib.sha256((path / info(path)["CFBundleExecutable"]).read_bytes()).hexdigest()

def guide_fingerprints(path):
    return {locale: hashlib.sha256((path / "guide" / (locale+".html")).read_bytes()).hexdigest()
            for locale in ("en","zh-Hans","zh-Hant","ja","ko")}

def container(udid, kind):
    return Path(sim("get_app_container", udid, BUNDLE, kind).stdout.strip())

def running(udid):
    # Query only the designated simulator. One bounded retry on a transient
    # CoreSimulator service timeout; never treat an unknown state as stopped.
    for attempt in range(2):
        try:
            output = sim("spawn", udid, "launchctl", "list", timeout=60).stdout
            return any(BUNDLE in line and line.split() and line.split()[0].isdigit() for line in output.splitlines())
        except subprocess.TimeoutExpired:
            if attempt: raise
            print("Transient launchctl timeout; rechecking existing simulator", flush=True)

def library_fingerprints(data):
    support = data / "Library/Application Support"
    result = {}
    for name in ("ioant-Note", "ioant-Clip-V2", "ioant-Clip-CloudKit-UI-Review"):
        directory = support / name
        if not directory.is_dir():
            continue
        for path in sorted(directory.rglob("*")):
            if path.is_symlink():
                raise RuntimeError("Unexpected symlink in simulator library")
            if not path.is_file():
                continue
            digest = hashlib.sha256()
            with path.open("rb") as handle:
                for chunk in iter(lambda: handle.read(1024*1024), b""):
                    digest.update(chunk)
            result[str(path.relative_to(support))] = digest.hexdigest()
    return result

def refresh(label, udid, device):
    print(label, device["name"], device["state"], flush=True)
    if device["state"] == "Shutdown":
        sim("boot", udid, timeout=60)
    elif device["state"] != "Booted":
        raise RuntimeError("Unexpected simulator state")
    sim("bootstatus", udid, "-b", timeout=120)
    installed = container(udid, "app")
    check_daily(installed)
    before = container(udid, "data").resolve()
    assert before.is_dir()
    if running(udid):
        sim("terminate", udid, BUNDLE)
        assert not running(udid), "Prior Clip process still running"
    # Preserve the existing container and verify fixed legacy/checkpoint files
    # byte-for-byte before launching. No uninstall or migration.
    snapshots = library_fingerprints(before)
    if digest(installed) != digest(app) or guide_fingerprints(installed) != guide_fingerprints(app):
        sim("install", udid, str(app), timeout=90)
    installed = container(udid, "app")
    assert check_daily(installed) and digest(installed) == digest(app)
    assert guide_fingerprints(installed) == guide_fingerprints(app), "Installed guide resources are stale"
    assert (installed / "Assets.car").read_bytes() == (app / "Assets.car").read_bytes()
    assert len(list((installed / "PlugIns").glob("*.appex"))) == 2
    after = container(udid, "data").resolve()
    assert after.is_dir()
    # CoreSimulator may relocate the data container during an in-place install.
    # Compare relative library contents, not the OS-assigned container UUID.
    assert library_fingerprints(after) == snapshots, "Existing library contents changed during install; no launch"
    print(label, "library files preserved:", len(snapshots), "container relocated:", after != before, flush=True)
    result = sim("launch", udid, BUNDLE, timeout=45)
    print(label, result.stdout.strip(), flush=True)
    assert running(udid), "Clip process not running"
    show_device(udid)
    print("PASS:", label, "latest executable and guide resources, preserved library contents, launch verified", flush=True)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", choices=["iPhone","iPad"])
    args = parser.parse_args()
    meta = check_daily(app)
    assert {1, 2}.issubset(set(meta.get("UIDeviceFamily", [])))
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/cloudkit/verify_simulator_smoke.py"), str(app), BUNDLE, "development"], check=True, timeout=60)
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/cloudkit/verify_capture_extensions.py"), "simulator", str(app)], check=True, timeout=60)
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/test_app_icons.py"), str(app)], check=True, timeout=60)
    inventory = json.loads(sim("list", "-j", "devices").stdout)["devices"]
    devices = {d["udid"]:d for ds in inventory.values() for d in ds if d.get("isAvailable")}
    failures = []
    for label, udid in DEVICES:
        if args.device and label != args.device: continue
        try:
            assert udid in devices, "Designated review simulator unavailable"
            refresh(label, udid, devices[udid])
        except Exception as error:
            print("FAIL:", label, str(error), flush=True)
            failures.append(label)
    if failures:
        sys.exit("Refresh incomplete: " + ", ".join(failures))

if __name__ == "__main__":
    main()
