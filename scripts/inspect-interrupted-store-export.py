#!/usr/bin/env python3
"""Read-only evidence for the exact previously interrupted local macOS export."""
import pathlib, json, plistlib, re, subprocess
root=pathlib.Path.home()/"Library/Caches/ioant-Clip-StoreCandidates/macos-79b76177-6w2zfw4y"
assert root.is_dir() and not root.is_symlink(), "Recorded output directory missing"
archive=root/"Clip.xcarchive"
app=archive/"Products/Applications/ioant-Clip-macOS.app"
print("ARCHIVE_EXISTS",archive.is_dir(), "APP_EXISTS",app.is_dir(), flush=True)
if app.is_dir():
    info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
    print("ARCHIVE_METADATA",json.dumps({k:info.get(k) for k in ("CFBundleIdentifier","CFBundleShortVersionString","CFBundleVersion","ClipCloudKitEnvironment","ClipStoreProductID")}),flush=True)
    p=subprocess.run(["/usr/bin/codesign","--verify","--deep","--strict",str(app)],capture_output=True,text=True,timeout=60)
    print("ARCHIVE_SIGNATURE_EXIT",p.returncode,flush=True)
print("RESULT_EXISTS",(root/"ils-result.json").is_file(),flush=True)
for f in sorted((root/"store-export").glob("*.pkg")):
    if f.is_file() and not f.is_symlink():
        print("EXPORTED_PKG",f.name,f.stat().st_size,flush=True)
        p=subprocess.run(["/usr/sbin/pkgutil","--check-signature",str(f)],capture_output=True,text=True,timeout=30)
        print("PKG_SIGNATURE_EXIT",p.returncode,flush=True)
for name in ("xcodebuild.log","xcode-export.log"):
    f=root/name
    if not f.is_file() or f.is_symlink(): continue
    with f.open("rb") as stream:
        stream.seek(max(0,f.stat().st_size-32768))
        tail=stream.read().decode("utf-8","replace")
    print("LOG",name,"bytes",f.stat().st_size,flush=True)
    # Only stage/error diagnostics, no raw environment or secret material.
    lines=[line for line in tail.splitlines() if re.search(r"error:|warning:|EXPORT |ARCHIVE |IDEDistribution|timed out|failed|keychain|certificate|signing|provision",line,re.I)]
    for line in lines[-18:]:
        if re.search(r"token|password|authorization:|private.key|secret|bearer",line,re.I): continue
        print(line[:400],flush=True)
print("READ_ONLY_RECOVERY_DIAGNOSTIC_DONE",flush=True)
