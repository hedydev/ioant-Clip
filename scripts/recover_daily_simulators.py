#!/usr/bin/env python3
"""Reconcile the known incomplete simulator activation; reuse verified artifact."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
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
    if device["state"] != "Booted":
        raise RuntimeError("Unexpected device state; no boot or reset in recovery")
    installed_result = sim("get_app_container", udid, BUNDLE, "app", check=False)
    if installed_result.returncode:
        print(label, "get_app_container exit=", installed_result.returncode,
              "detail=", installed_result.stderr.strip()[:400], flush=True)
        raw = sim("listapps", udid).stdout.strip()
        # simctl emits OpenStep dictionary syntax on some Xcode releases.
        # Require recognizable non-empty app inventory and no Clip identifier.
        try:
            apps = plistlib.loads(raw.encode())
            absent = isinstance(apps, dict) and bool(apps) and BUNDLE not in apps
        except plistlib.InvalidFileException:
            absent = raw.startswith("{") and raw.endswith("}") and "CFBundleIdentifier" in raw and BUNDLE not in raw
        if not absent:
            raise RuntimeError("Cannot establish Clip absent from simulator inventory; no replacement")
        print(label, "Clip absent in simulator app inventory; installing verified local debug artifact", flush=True)
        sim("install", udid, str(app), timeout=90)
    else:
        installed = Path(installed_result.stdout.strip())
        check_daily(installed)
        # iPad was already upgraded by the prior operation. Do not repeat.
        if digest(installed) != digest(app):
            raise RuntimeError("Installed binary differs; no second install in recovery")
    installed = container(udid, "app")
    check_daily(installed)
    assert digest(installed) == digest(app), "Executable mismatch"
    assert (installed / "Assets.car").read_bytes() == (app / "Assets.car").read_bytes()
    assert len(list((installed / "PlugIns").glob("*.appex"))) == 2
    data = container(udid, "data").resolve()
    support = data / "Library/Application Support"
    print(label, "current data container exists:", data.is_dir(),
          "V2 root present:", (support/"ioant-Clip-V2").is_dir(),
          "legacy library present:", (support/"ioant-Note").is_dir(), flush=True)
    assert data.is_dir()
    if running(udid):
        sim("terminate", udid, BUNDLE)
        assert not running(udid)
    result = sim("launch", udid, BUNDLE, timeout=45)
    print(label, result.stdout.strip(), flush=True)
    assert running(udid), "Clip process not running"
    show_device(udid)
    print("PASS:", label, "latest executable and launch verified; prior container equivalence not established", flush=True)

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
