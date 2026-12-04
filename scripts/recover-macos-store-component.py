#!/usr/bin/env python3
"""Create one private component PKG from the exact verified 472 archive.
Preserve the timed-out job and its evidence. No Xcode build, install, or upload.
"""
import hashlib, json, pathlib, plistlib, subprocess, sys, tempfile
from store_signing_preflight import installer_identity, find_app, write_result
ROOT=pathlib.Path(__file__).resolve().parents[1]
SOURCE_COMMIT="79b76177a907aae9ee7da20aa71d76bcb6e57ab7"
parent=pathlib.Path.home()/"Library/Caches/ioant-Clip-StoreCandidates"
source=parent/"macos-79b76177-6w2zfw4y"
assert source.is_dir() and not source.is_symlink()
archive=source/"Clip.xcarchive"
app=archive/"Products/Applications/ioant-Clip-macOS.app"
assert app.is_dir() and not app.is_symlink()
assert not (source/"ils-result.json").exists(), "Original result exists; reconcile, do not replay"
plan=json.loads((source/"StoreSigningPlan.json").read_text())
assert plan["team"]=="64RS366WKG" and plan["platform"]=="macos"
info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
assert info["CFBundleVersion"]=="472" and info["CFBundleShortVersionString"]=="0.1.0"
assert info["CFBundleIdentifier"]=="com.ioant.clip" and info["ClipCloudKitEnvironment"]=="Production"
assert not info.get("ClipStoreProductID")
output=pathlib.Path(tempfile.mkdtemp(prefix="macos-472-component-",dir=parent))
print("COMPONENT_OUTPUT",output,flush=True)
print("ARCHIVE_SOURCE_COMMIT",SOURCE_COMMIT,flush=True)
def run(stage,args,timeout):
    print("STAGE",stage,flush=True)
    log=output/(stage+".log")
    with log.open("xb") as f:
        try: result=subprocess.run(args,stdout=f,stderr=subprocess.STDOUT,timeout=timeout)
        except subprocess.TimeoutExpired:
            print("STAGE_TIMEOUT",stage,flush=True)
            raise RuntimeError("Bounded stage timed out: "+stage)
    if result.returncode:
        print(log.read_text(errors="replace")[-3500:],flush=True)
        raise RuntimeError(stage+" failed")
    print("STAGE_PASSED",stage,flush=True)
    return log
verify=[sys.executable,str(ROOT/"scripts/ils-verify-package.py"),"macos-appstore"]
suffix=[plan["team"],"0.1.0","472",plan["identity"],str(source/"StoreSigningPlan.json")]
run("archive-verification",verify+[str(app)]+suffix,180)
raw=subprocess.check_output(["/usr/bin/security","find-identity","-v","-p","basic"],text=True,timeout=20)
identity=installer_identity(plan["team"],raw)
unsigned=output/"Clip-unsigned.pkg"
signed=output/"Clip.pkg"
run("component-build",["/usr/bin/productbuild","--component",str(app),"/Applications",str(unsigned)],90)
assert unsigned.is_file() and unsigned.stat().st_size>0
# Do not alter the keychain or disable timestamp checks. Separate packaging from
# signing to identify which operation hangs. Never mark the unsigned PKG as accepted.
run("installer-sign",["/usr/bin/productsign","--sign",identity,str(unsigned),str(signed)],90)
sig=run("installer-verify",["/usr/sbin/pkgutil","--check-signature",str(signed)],45)
assert identity in sig.read_text(), "Installer identity mismatch"
expanded=output/"expanded"
run("expand",["/usr/sbin/pkgutil","--expand-full",str(signed),str(expanded)],60)
exported=find_app(expanded,"macos")
run("exported-app-verification",verify+[str(exported)]+suffix,180)
run("icons",[sys.executable,str(ROOT/"scripts/test_app_icons.py"),str(exported)],60)
run("localization",[sys.executable,str(ROOT/"scripts/test_localization.py"),str(exported)],60)
write_result(output/"ils-result.json",signed,"macos","0.1.0","472")
print("VERIFIED_PRIVATE_COMPONENT_CANDIDATE",json.dumps({"archive_commit":SOURCE_COMMIT,**json.loads((output/"ils-result.json").read_text())}),flush=True)
