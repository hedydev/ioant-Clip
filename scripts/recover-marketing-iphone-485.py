#!/usr/bin/env python3
"""Resume capture from the verified build 485; never rebuild or touch daily devices."""
import os,pathlib,subprocess,plistlib
root=pathlib.Path(__file__).resolve().parents[1]
base="4dd3fee41d453a054c547a24c51e48087ee037bb"
work=pathlib.Path.home()/"Library/Caches/ioant-Clip-Marketing/4dd3fee41d45-z70nyd7m"
app=work/"DerivedData/Build/Products/Release-iphonesimulator/ioant-Clip-iOS.app"
assert work.is_dir() and not work.is_symlink()
assert subprocess.check_output(["git","-C",str(work/"source"),"rev-parse","HEAD"],text=True).strip()==base
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info.get("CFBundleShortVersionString")=="1.0.0" and info.get("CFBundleVersion")=="485"
assert not info.get("ClipStoreProductID")
assert not (work/"screenshots-recovery").exists()
os.environ["PYTHONDONTWRITEBYTECODE"]="1"
subprocess.run(["python3","scripts/capture-marketing-iphone.py","--app",str(app),"--version","1.0.0","--build","485","--commit",base,"--output",str(work/"screenshots-recovery")],cwd=root,check=True,timeout=520)
