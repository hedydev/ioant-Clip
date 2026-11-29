"""Read-only inspection of the daily macOS build; never change Dock or app data."""
import hashlib
import plistlib
import subprocess
from datetime import datetime, timezone
from pathlib import Path

root = Path(__file__).resolve().parents[2]
cache = Path("/Volumes/LunaDrive/DeveloperCache")
derived = cache / "projects/ioant-clip/DerivedData" if cache.is_dir() else root / "DerivedData"
app = derived / "CloudKitCaptureExtensions/macOS/Build/Products/Debug/ioant-Clip-macOS.app"
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
assert info.get("CFBundleIdentifier") == "com.ioant.clip.macos"
print("Bundle:", app, flush=True)
print("Bundle modified UTC:", datetime.fromtimestamp((app / "Contents/Info.plist").stat().st_mtime, timezone.utc).isoformat(), flush=True)
for key in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString", "CFBundleIconFile", "CFBundleIconName"):
    print(key + ":", info.get(key, "<absent>"), flush=True)
resources = app / "Contents/Resources"
for path in sorted(resources.glob("*.icns")):
    print("Icon:", path.name, "bytes:", path.stat().st_size, "SHA256:", hashlib.sha256(path.read_bytes()).hexdigest(), flush=True)
assets = resources / "Assets.car"
print("Assets.car bytes:", assets.stat().st_size if assets.is_file() else 0, flush=True)
subprocess.run(["/usr/bin/python3", str(root / "scripts/test_app_icons.py"), str(app)], check=True)
icon = resources / (Path(info["CFBundleIconFile"]).stem + ".icns")
subprocess.run(["/usr/bin/sips", "-g", "pixelWidth", "-g", "pixelHeight", str(icon)], check=True)
print("PASS: icon embedded and readable; visual Dock acceptance remains separate.")
