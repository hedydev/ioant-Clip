"""Explicit two-phase continuation of the already committed V2 fixture.

Only a booted, dedicated iPhone simulator with the exact test name is eligible.
No boot/erase/uninstall, existing daily app replacement or Mac prepare.
Account probe never writes CloudKit records. Resume cannot replay an attempt.
"""
import json, os, pathlib, plistlib, subprocess, sys, time

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE = pathlib.Path("/Volumes/LunaDrive/DeveloperCache")
DERIVED = (CACHE/"projects/ioant-clip/DerivedData" if CACHE.is_dir() and os.access(CACHE,os.W_OK) else ROOT/"DerivedData")
APP = DERIVED/"CloudKitSmoke/SimulatorV2Registered/Build/Products/Debug-iphonesimulator/ioant-Clip-iOS.app"
BUNDLE = "com.ioant.clip.ios"
NAME = "ioant-Clip V2 CloudKit Test"
LEGACY = {"com.ioant.note.ios","com.ioant.clip.ios.simsmoke","com.ioant.clip.ios.simsmoke.v2"}
ACCOUNT_RESULT = "cloudkit-v2-account-result.txt"
RESUME_RESULT = "cloudkit-v2-cross-result.txt"
OWNER = "clip-v2-registered-test-owner.json"

def select_device(devices):
    candidates = [d for ds in devices.values() for d in ds
                  if d.get("name")==NAME and d.get("state")=="Booted"
                  and d.get("isAvailable") and "iPhone" in d.get("deviceTypeIdentifier","")]
    if len(candidates)!=1:
        raise SystemExit("BLOCKED: exactly one booted dedicated iPhone named "+NAME+" is required; no device changed")
    return candidates[0]["udid"]

def sim(*args,timeout=30,check=True):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,timeout=timeout,check=check)

def installed(udid,bundle):
    return sim("get_app_container",udid,bundle,"app",check=False).returncode==0

def test_data(udid):
    app = pathlib.Path(sim("get_app_container",udid,BUNDLE,"app").stdout.strip())
    info = plistlib.loads((app/"Info.plist").read_bytes())
    if info.get("CFBundleIdentifier")!=BUNDLE or info.get("ClipCloudKitSmoke")!="YES" or info.get("ClipCloudKitEnvironment")!="Development":
        raise SystemExit("BLOCKED: existing app is not the isolated registered smoke")
    return pathlib.Path(sim("get_app_container",udid,BUNDLE,"data").stdout.strip())/"Documents"

def result_ok(path):
    return path.is_file() and "CloudKit account status: available\n" in path.read_text() and "RESULT: PASS\n" in path.read_text()

def run_phase(udid,docs,flag,name):
    result = docs/name
    if result.exists():
        raise SystemExit("BLOCKED: prior phase result retained; do not repeat")
    # Persist the attempt before launch: timeout/error is not authorization to retry.
    marker = docs/(name+".attempt")
    with marker.open("x") as f:
        f.write(flag+"\n")
    launched = False
    try:
        print(sim("launch",udid,BUNDLE,flag,timeout=45).stdout.strip(),flush=True)
        launched = True
        last = ""
        for _ in range(120):
            if result.is_file():
                current = result.read_text()
                if current!=last:
                    print(current,flush=True)
                    last=current
                if "RESULT: PASS\n" in current: return
                if "RESULT: FAIL" in current or "RESULT: BLOCKED" in current:
                    raise SystemExit("BLOCKED: phase failed; preserve exact evidence")
            time.sleep(2)
        raise SystemExit("BLOCKED: phase outcome unknown; do not replay")
    finally:
        if launched:
            print("Owned test app terminate exit:",sim("terminate",udid,BUNDLE,check=False).returncode,flush=True)

def main():
    if sys.argv[1:] not in (["--account"],["--resume"]):
        raise SystemExit("Explicit --account or --resume required")
    account = sys.argv[1]=="--account"
    udid = select_device(json.loads(sim("list","-j","devices","booted").stdout)["devices"])
    if any(installed(udid,b) for b in LEGACY):
        raise SystemExit("BLOCKED: dedicated target contains another Clip installation")
    if account:
        if installed(udid,BUNDLE):
            raise SystemExit("BLOCKED: registered bundle already installed; no replacement")
        subprocess.run(["/usr/bin/python3",str(ROOT/"scripts/cloudkit/verify_simulator_smoke.py"),str(APP),BUNDLE,"v2-registered"],check=True)
        sim("install",udid,str(APP),timeout=60)
        docs = test_data(udid)
        docs.mkdir(exist_ok=True)
        with (docs/OWNER).open("x") as f:
            json.dump({"udid":udid,"bundle":BUNDLE,"fixture":"B192F7C8-320C-4985-84BF-A541A79D2E07"},f)
        run_phase(udid,docs,"--clip-v2-cross-account",ACCOUNT_RESULT)
        if not result_ok(docs/ACCOUNT_RESULT):
            raise SystemExit("BLOCKED: account status not confirmed")
        print("PASS: registered simulator account probe; no cloud records written",flush=True)
    else:
        docs = test_data(udid)
        owner = json.loads((docs/OWNER).read_text())
        if owner!={"udid":udid,"bundle":BUNDLE,"fixture":"B192F7C8-320C-4985-84BF-A541A79D2E07"} or not result_ok(docs/ACCOUNT_RESULT):
            raise SystemExit("BLOCKED: exact ownership and successful account probe required")
        if (docs/RESUME_RESULT).exists() or (docs/(RESUME_RESULT+".attempt")).exists():
            raise SystemExit("BLOCKED: prior phone attempt exists; reconcile original outcome")
        runner = ["bash",str(ROOT/"scripts/cloudkit/run_signed_smoke_mac.sh")]
        subprocess.run(runner+["--clip-v2-cross-inspect"],check=True,timeout=120)
        run_phase(udid,docs,"--clip-v2-cross-phone",RESUME_RESULT)
        subprocess.run(runner+["--clip-v2-cross-verify"],check=True,timeout=180)
    print("Test app and evidence retained; no daily app or simulator lifecycle changed.",flush=True)

if __name__=="__main__":
    main()
