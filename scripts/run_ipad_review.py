"""Launch the owner's existing iPad review device; do not replace an installed app."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
from simulator_frontend import show_device

ROOT = Path(__file__).resolve().parents[1]
UDID = "9709BD89-EB86-4F23-9776-1040742D0CFC"
BUNDLE = "com.ioant.clip.ios"


def sim(*args, timeout=30):
    return subprocess.check_output(["/usr/bin/xcrun", "simctl", *args],
        text=True, stderr=subprocess.STDOUT, timeout=timeout).strip()


def find_device(inventory):
    candidates = [(runtime, d) for runtime, devices in inventory["devices"].items()
        for d in devices if d["udid"].upper() == UDID and d.get("isAvailable")
        and d["name"].startswith("iPad Pro 13-inch")]
    if len(candidates) != 1:
        raise RuntimeError("Exact authorized iPad not available; no device changed")
    return candidates[0]


def main():
    runtime, device = find_device(json.loads(sim("list", "-j", "devices")))
    print("Review iPad:", device["name"], runtime, UDID, device["state"], flush=True)
    if device["state"] == "Shutdown":
        sim("boot", UDID, timeout=60)
    elif device["state"] != "Booted":
        raise RuntimeError("Unexpected iPad state; no further changes")
    # Boot first: Device Hub can ignore a request for a shut-down simulator.
    sim("bootstatus", UDID, "-b", timeout=120)
    try:
        installed = Path(sim("get_app_container", UDID, BUNDLE, "app"))
    except subprocess.CalledProcessError as error:
        if not any(s in error.output.lower() for s in ("no such file", "not installed", "could not find")):
            raise
        cache = Path("/Volumes/LunaDrive/DeveloperCache")
        derived = cache / "projects/ioant-clip/DerivedData" if cache.is_dir() and os.access(cache, os.W_OK) else ROOT / "DerivedData"
        app = derived / "CloudKitCaptureExtensions/SimulatorResponsiveLibrary/Build/Products/Debug-iphonesimulator/ioant-Clip-iOS.app"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        if (info.get("CFBundleIdentifier") != BUNDLE or 2 not in info.get("UIDeviceFamily", [])
                or "iPhoneSimulator" not in info.get("CFBundleSupportedPlatforms", [])
                or info.get("ClipCloudKitDevelopment") != "YES"):
            raise RuntimeError("Unexpected simulator build; refusing install")
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True, timeout=30)
        subprocess.run(["/usr/bin/python3", str(ROOT / "scripts/test_app_icons.py"), str(app)], check=True, timeout=30)
        sim("install", UDID, str(app), timeout=60)
        installed = Path(sim("get_app_container", UDID, BUNDLE, "app"))
        print("Installed existing signed simulator artifact; no previous app replaced.", flush=True)
    info = plistlib.loads((installed / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE or 2 not in info.get("UIDeviceFamily", []):
        raise RuntimeError("Installed app is not the expected iPad-compatible Clip")
    print("Installed version:", info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"), flush=True)
    print("Launched:", sim("launch", UDID, BUNDLE, timeout=45), flush=True)
    show_device(UDID)
    print("Review device intentionally left running; no other device modified.", flush=True)


if __name__ == "__main__":
    main()
