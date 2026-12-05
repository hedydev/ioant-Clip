#!/usr/bin/env python3
"""Build a fresh isolated simulator screenshot candidate. No live account or daily app mutations."""
import json, os, pathlib, plistlib, re, subprocess, tempfile
ROOT=pathlib.Path(__file__).resolve().parents[1]
def run(argv, cwd=ROOT, timeout=60):
    subprocess.run(argv,cwd=cwd,check=True,timeout=timeout)
def output(argv):
    return subprocess.check_output(argv,cwd=ROOT,text=True,timeout=30).strip()
def main():
    assert output(["git","status","--porcelain"])==""
    head=output(["git","rev-parse","HEAD"])
    version=re.findall(r"^\s*MARKETING_VERSION:\s*['\"]([0-9]+\.[0-9]+\.[0-9]+)['\"]",(ROOT/"project.yml").read_text(),re.M)
    assert version==["1.0.0"]
    build=output(["git","rev-list","--count","HEAD"])
    parent=pathlib.Path.home()/"Library/Caches/ioant-Clip-Marketing"
    parent.mkdir(mode=0o700,parents=True,exist_ok=True)
    work=pathlib.Path(tempfile.mkdtemp(prefix=head[:12]+"-",dir=parent))
    snapshot=work/"source"
    # A clone from the exact local tracked commit, not the mutable daily checkout.
    run(["git","clone","--quiet","--no-hardlinks","--no-checkout","--",str(ROOT),str(snapshot)],timeout=90)
    run(["git","checkout","--quiet","--detach",head],cwd=snapshot,timeout=90)
    assert subprocess.check_output(["git","rev-parse","HEAD"],cwd=snapshot,text=True).strip()==head
    os.environ["USER"]=output(["id","-un"]);os.environ["LOGNAME"]=os.environ["USER"]
    os.environ["PYTHONDONTWRITEBYTECODE"]="1"
    run(["python3","scripts/prepare_capture_extensions.py"],cwd=snapshot)
    # Screenshot-only fixture build: omit live StoreKit product in the disposable checkout.
    # This is not a signed release, not installed on the daily device, and not a hidden Pro unlock.
    plist=snapshot/"Config/CloudKitReview-Info.plist"
    data=plistlib.loads(plist.read_bytes())
    assert data.pop("ClipStoreProductID")=="com.ioant.clip.pro.lifetime"
    plist.write_bytes(plistlib.dumps(data))
    spec=snapshot/".clip-marketing-build.yml"
    spec.write_bytes((snapshot/"GeneratedExtensions/project.yml").read_bytes())
    run(["xcodegen","generate","--spec",str(spec)],cwd=snapshot)
    derived=work/"DerivedData"
    log=work/"xcodebuild.log"
    print("MARKETING_BUILD_BEGIN",head,version[0],build,str(work),flush=True)
    with log.open("w") as f:
        p=subprocess.run(["xcodebuild","-project","ioant-Clip.xcodeproj","-scheme","ioant-Clip-iOS","-configuration","Release","-destination","generic/platform=iOS Simulator","-derivedDataPath",str(derived),"MARKETING_VERSION="+version[0],"CURRENT_PROJECT_VERSION="+build,"ARCHS=arm64","ONLY_ACTIVE_ARCH=NO","CODE_SIGN_STYLE=Manual","CODE_SIGN_IDENTITY=-","CODE_SIGNING_ALLOWED=YES","CODE_SIGNING_REQUIRED=YES","CLIP_UPDATE_CHANNEL=","CLIP_UPDATE_FEED_URL=","build"],cwd=snapshot,stdout=f,stderr=subprocess.STDOUT,timeout=280)
    if p.returncode:
        print("\n".join(log.read_text(errors="replace").splitlines()[-35:]),flush=True)
        raise RuntimeError("isolated screenshot build failed")
    app=derived/"Build/Products/Release-iphonesimulator/ioant-Clip-iOS.app"
    assert app.is_dir()
    info=plistlib.loads((app/"Info.plist").read_bytes())
    assert info.get("CFBundleShortVersionString")==version[0] and info.get("CFBundleVersion")==build and not info.get("ClipStoreProductID")
    run(["python3","scripts/test_app_icons.py",str(app)])
    run(["python3","scripts/test_localization.py",str(app)])
    print("MARKETING_BUILD_VERIFIED",str(app),flush=True)
    # Screenshots are produced in the unique private cache; only disposable simulator is used.
    run(["python3","scripts/capture-marketing-iphone.py","--app",str(app),"--version",version[0],"--build",build,"--commit",head,"--output",str(work/"screenshots")],timeout=500)
    print("MARKETING_RECEIPT",str(work/"screenshots/manifest.json"),flush=True)
    assert output(["git","status","--porcelain"])==""
if __name__=="__main__":main()
