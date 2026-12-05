#!/usr/bin/env python3
"""Package an already distribution-signed Mac archive for private Store acceptance.

No upload, install, provisioning changes, keychain modifications, or archive writes.
The caller verifies the signed output before publishing a result contract.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

from store_signing_preflight import installer_identity

ROOT=Path(__file__).resolve().parents[1]

def run_stage(output, name, argv, timeout):
    print("STORE_MAC_STAGE", name, flush=True)
    log=output/(name+".log")
    with log.open("xb") as stream:
        try:
            result=subprocess.run(argv,stdout=stream,stderr=subprocess.STDOUT,timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(name+" timed out; preserve archive and inspect "+str(log)) from exc
    if result.returncode:
        print(log.read_text(errors="replace")[-3500:],flush=True)
        raise RuntimeError(name+" failed; see "+str(log))
    print("STORE_MAC_STAGE_PASSED",name,flush=True)

def package(archive, output, team, version, build, identity, plan, installer, commerce_validation=False):
    if os.environ.get("ILS_PUBLISH_MODE")!="artifact-only" or os.environ.get("ILS_ENVIRONMENT")!="Production" or os.environ.get("ILS_LANE")!="macos-appstore":
        raise RuntimeError("Production artifact-only macOS lane required")
    if not output.is_absolute() or output.is_symlink() or not output.is_dir():
        raise RuntimeError("Expected existing absolute job output")
    if archive.is_symlink() or archive.resolve()!=output.resolve()/"Clip.xcarchive":
        raise RuntimeError("Archive must belong to this job")
    if plan.is_symlink() or plan.resolve()!=output.resolve()/"StoreSigningPlan.json":
        raise RuntimeError("Signing plan must belong to this job")
    app=archive/"Products/Applications/ioant-Clip-macOS.app"
    if not app.is_dir() or app.is_symlink() or not app.resolve().is_relative_to(archive.resolve()):
        raise RuntimeError("Expected archived Clip application")
    metadata=json.loads(plan.read_text())
    if (metadata.get("team"),metadata.get("platform"),metadata.get("identity"))!=(team,"macos",identity):
        raise RuntimeError("Signing plan mismatch")
    export=output/"store-export"
    unsigned=output/"Clip-unsigned.pkg"
    if export.exists() or export.is_symlink() or unsigned.exists() or unsigned.is_symlink():
        raise RuntimeError("Refusing to overwrite an earlier export")
    verify_args=[sys.executable,str(ROOT/"scripts/ils-verify-package.py"),"macos-appstore",str(app),team,version,build,identity,str(plan)]
    if commerce_validation:
        if os.environ.get("CLIP_PRIVATE_COMMERCE_VALIDATION")!="1": raise RuntimeError("Explicit private commerce validation required")
        verify_args.append("--commerce-validation")
    run_stage(output,"mac-archive-verification",verify_args,180)
    raw=subprocess.check_output(["/usr/bin/security","find-identity","-v","-p","basic"],text=True,timeout=20)
    if installer_identity(team,raw)!=installer:
        raise RuntimeError("Selected installer identity changed")
    export.mkdir(mode=0o700)
    signed=export/"ioant-Clip-macOS.pkg"
    run_stage(output,"mac-component-build",["/usr/bin/productbuild","--component",str(app),"/Applications",str(unsigned)],90)
    if not unsigned.is_file() or unsigned.is_symlink() or unsigned.stat().st_size==0:
        raise RuntimeError("Missing unsigned component package")
    run_stage(output,"mac-installer-sign",["/usr/bin/productsign","--sign",installer,str(unsigned),str(signed)],90)
    if not signed.is_file() or signed.is_symlink() or signed.stat().st_size==0:
        raise RuntimeError("Missing signed package")
    # The signed package still requires the caller's independent signature,
    # embedded app, resource and hash verification. Never emit ils-result here.
    return signed

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("archive","output","plan"): p.add_argument("--"+name,type=Path,required=True)
    for name in ("team","version","build","identity","installer"): p.add_argument("--"+name,required=True)
    p.add_argument("--commerce-validation",action="store_true")
    args=p.parse_args()
    package(**vars(args))
if __name__=="__main__": main()
