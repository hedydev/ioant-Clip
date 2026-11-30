import json, os, pathlib, subprocess, time
root = pathlib.Path(__file__).resolve().parents[2]
cache = pathlib.Path("/Volumes/LunaDrive/DeveloperCache")
derived = (cache/"projects/ioant-clip/DerivedData" if cache.is_dir() and os.access(cache,os.W_OK) else root/"DerivedData")
app = derived/"CloudKitSmoke/SimulatorV2/Build/Products/Debug-iphonesimulator/ioant-Clip-iOS.app"
bundle = "com.ioant.clip.ios.simsmoke.v2"
def sim(*args, timeout=30, check=True):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,timeout=timeout,check=check)
subprocess.run(["/usr/bin/python3",str(root/"scripts/cloudkit/verify_simulator_smoke.py"),str(app),bundle,"v2"],check=True)
devices = json.loads(sim("list","-j","devices","booted").stdout)["devices"]
phones = [d for ds in devices.values() for d in ds if d["state"]=="Booted" and d.get("isAvailable") and d["name"].startswith("iPhone")]
if len(phones)!=1:
    raise SystemExit("BLOCKED: exactly one booted iPhone required before any CloudKit write")
udid = phones[0]["udid"]
if sim("get_app_container",udid,bundle,"app",check=False).returncode==0:
    raise SystemExit("BLOCKED: existing V2 test installation; no replacement or cloud write")
print("Owned V2 test target:",phones[0]["name"],udid,flush=True)
sim("install",udid,str(app),timeout=60)
print("Installed isolated V2 smoke, daily app untouched",flush=True)
# From this point an ambiguous failure retains all evidence. Never rerun automatically.
runner = ["bash",str(root/"scripts/cloudkit/run_signed_smoke_mac.sh")]
subprocess.run(runner+["--clip-v2-cross-prepare"],check=True,timeout=300)
launched = False
try:
    print(sim("launch",udid,bundle,"--clip-v2-cross-phone",timeout=45).stdout.strip(),flush=True)
    launched = True
    data = pathlib.Path(sim("get_app_container",udid,bundle,"data").stdout.strip())
    result = data/"Documents/cloudkit-v2-cross-result.txt"
    last = ""
    for _ in range(120):
        if result.is_file():
            latest = result.read_text()
            if latest!=last:
                print(latest,flush=True)
                last=latest
            if "RESULT: PASS\n" in latest: break
            if "RESULT: FAIL" in latest or "RESULT: BLOCKED" in latest: raise SystemExit(1)
        time.sleep(2)
    else: raise SystemExit("BLOCKED: V2 test result unknown; reconcile exact zone, do not replay")
    subprocess.run(runner+["--clip-v2-cross-verify"],check=True,timeout=180)
finally:
    if launched:
        print("Owned test app terminate exit:",sim("terminate",udid,bundle,check=False).returncode,flush=True)
    print("Test installation and evidence retained; no daily app or simulator lifecycle changes.",flush=True)
