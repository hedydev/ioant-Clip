#!/usr/bin/env python3
"""Check generated shared artwork and ensure Xcode can read the actual project."""
import json, os, subprocess, sys, tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[1]
# Match the noninteractive ILS build environment initialization.
username=subprocess.check_output(["/usr/bin/id","-un"],text=True).strip()
assert username
os.environ.update(USER=username,LOGNAME=username)
subprocess.run([sys.executable,"scripts/prepare_capture_extensions.py"],cwd=root,check=True)
generated=root/"GeneratedExtensions"
spec=json.loads((generated/"project.yml").read_text())
asset="GeneratedExtensions/ShareBrandAssets/Brand.xcassets"
canonical=root/"App/Resources/Brand.xcassets"
def files(path):return {str(p.relative_to(path)):p.read_bytes() for p in path.rglob("*") if p.is_file()}
assert files(canonical)==files(root/asset)
for platform in ("macOS","iOS"):
 sources=spec["targets"]["ioant-Clip-"+platform+"-Share"]["sources"]
 assert {"path":asset,"buildPhase":"resources"} in sources
 assert not any(isinstance(p,dict) and p.get("path","").startswith("App/") for p in sources)
# Generate a unique spec at repo root (paths relative to root) and inspect Xcode.
fd,path=tempfile.mkstemp(prefix=".clip-extension-build.",suffix=".yml",dir=root)
os.close(fd)
try:
 Path(path).write_bytes((generated/"project.yml").read_bytes())
 subprocess.run(["xcodegen","generate","--spec",path],cwd=root,check=True,timeout=60)
 subprocess.run(["xcodebuild","-list","-project","ioant-Clip.xcodeproj"],cwd=root,check=True,timeout=60)
finally:
 Path(path).unlink(missing_ok=True)
print("PASS: Xcode reads extension-enabled project; canonical Share logo preserved",flush=True)
