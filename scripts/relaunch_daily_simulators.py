#!/usr/bin/env python3
"""In-place refresh of only the two owner-designated Clip development simulators."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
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

def container(udid, kind):
    return Path(sim("get_app_container", udid, BUNDLE, kind).stdout.strip())

def running(udid):
    return any(BUNDLE in line and line.split()[0].isdigit() for line in sim("spawn", udid, "launchctl", "list").stdout.splitlines())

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
    support = before / "Library/Application Support"
    rels = [Path("ioant-Note") / name for name in (
        "notes.json", "notes.sqlite3", "cloudkit-remote-checkpoint-v1.json")]
    snapshots = {rel: hashlib.sha256((support/rel).read_bytes()).hexdigest()
                 for rel in rels if (support/rel).is_file()}
    if digest(installed) != digest(app):
        sim("install", udid, str(app), timeout=90)
    installed = container(udid, "app")
    assert check_daily(installed) and digest(installed) == digest(app)
    assert (installed / "Assets.car").read_bytes() == (app / "Assets.car").read_bytes()
    assert len(list((installed / "PlugIns").glob("*.appex"))) == 2
    assert container(udid, "data").resolve() == before, "Data container changed"
    assert all((support/rel).is_file() and hashlib.sha256((support/rel).read_bytes()).hexdigest()==value
               for rel,value in snapshots.items()), "Existing data changed during install"
    result = sim("launch", udid, BUNDLE, timeout=45)
    print(label, result.stdout.strip(), flush=True)
    assert running(udid), "Clip process not running"
    show_device(udid)
    print("PASS:", label, "latest executable, preserved container, launch verified", flush=True)

def main():
    meta = check_daily(app)
    assert {1, 2}.issubset(set(meta.get("UIDeviceFamily", [])))
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/cloudkit/verify_simulator_smoke.py"), str(app), BUNDLE, "development"], check=True, timeout=60)
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/cloudkit/verify_capture_extensions.py"), "simulator", str(app)], check=True, timeout=60)
    subprocess.run(["/usr/bin/python3", str(ROOT/"scripts/test_app_icons.py"), str(app)], check=True, timeout=60)
    inventory = json.loads(sim("list", "-j", "devices").stdout)["devices"]
    devices = {d["udid"]:d for ds in inventory.values() for d in ds if d.get("isAvailable")}
    failures = []
    for label, udid in DEVICES:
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
