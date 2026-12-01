#!/usr/bin/env python3
"""Validate the reported architecture failure and a fresh local ILS package-only job.

Operator-authorized diagnostic task, not a product build entrypoint.
Never install apps, publish releases, change signing identities or start
another job if the ILS already has a build in progress.
"""
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time
import hashlib
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
ILS = Path.home() / "Documents/workspace/ioant-localservice"
URL = "http://127.0.0.1:8787"
OLD = "83e0bae3027c0a33681ae6e5f0e947e16d3180b5"
HEAD = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()

# Read the exact failed commit's compiler output without rebuilding it.
for cache in (Path("/Volumes/LunaDrive/DeveloperCache/projects/ioant-clip/DerivedData"), ROOT/"DerivedData/ILS"):
    app = cache / "macos-test" / OLD[:12] / "Build/Products/Release/ioant-Clip-macOS.app"
    info = app / "Contents/Info.plist"
    if info.is_file():
        executable = app / "Contents/MacOS" / plistlib.loads(info.read_bytes())["CFBundleExecutable"]
        result = subprocess.run(["/usr/bin/lipo", "-archs", str(executable)], capture_output=True, text=True, check=True)
        print("PREVIOUS_FAILED_BINARY_ARCHITECTURES=" + result.stdout.strip(), flush=True)

spec = importlib.util.spec_from_file_location("ils_import", ILS/"scripts/import-ils-project.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
token = (ILS/".localservice/admin-token").read_text().strip()
assert len(token) >= 32
source = mod.api(URL, token, "GET", "/api/projects/ioant-clip/build-source")
assert source["path"] == str(ROOT) and source["branch"] == "main", "Unexpected Clip source binding"
assert source.get("head") == HEAD, "ILS current source differs from pinned validation commit"
profiles = mod.api(URL, token, "GET", "/api/projects/ioant-clip/release-profiles")
profile = next(p for p in profiles if p["id"] == "macos-test")
assert profile["lane"] == "macos-test" and profile["architecture"] == "arm64"
assert profile["build_command"] == "bash scripts/ils-build-macos.sh --test"
jobs = mod.api(URL, token, "GET", "/api/projects/ioant-clip/builds")
assert not any(j["status"] == "running" for j in jobs), "A Clip ILS build is already running"
print("ILS_MACOS_ARM64_ACCEPTANCE_START head=" + HEAD, flush=True)
job = mod.api(URL, token, "POST", "/api/projects/ioant-clip/internal-builds", {"profile": "macos-test"})
jobid = job["id"]
assert job.get("lane") == "macos-test" and job.get("commit") == HEAD
print("ILS_JOB_ID=" + jobid, flush=True)
deadline = time.monotonic() + 480
last = None
while time.monotonic() < deadline:
    jobs = mod.api(URL, token, "GET", "/api/projects/ioant-clip/builds")
    state = next((j for j in jobs if j.get("id") == jobid), None)
    if state:
        stage = (state.get("status"), state.get("stage"), state.get("stage_state"))
        if stage != last:
            print("ILS_JOB_STATE=" + str(stage), flush=True)
            last = stage
        if state.get("status") in ("succeeded", "failed", "canceled", "cancelled"):
            if state["status"] != "succeeded":
                print("ILS_JOB_ERROR=" + str(state.get("error", ""))[:1000], flush=True)
                log = ILS/".localservice/builds"/jobid/"build.log"
                if log.is_file():
                    print("ILS_BUILD_LOG_TAIL="+log.read_text(errors="replace")[-6000:], flush=True)
                raise SystemExit(1)
            result = state.get("result") or {}
            assert result.get("architecture") == "arm64", "Unexpected result architecture"
            assert result.get("distribution") == "apple-development", "Unexpected signing distribution"
            assert result.get("lane") == "macos-test"
            assert result.get("status") == "succeeded"
            artifact = Path(result["artifact"])
            if not artifact.is_absolute():
                artifact = ILS/".localservice/builds"/jobid/"output"/artifact
            assert artifact.is_file() and artifact.suffix == ".dmg"
            digest = hashlib.sha256(artifact.read_bytes()).hexdigest()
            assert digest == result.get("sha256"), "DMG hash differs from ILS result"
            subprocess.run(["/usr/bin/hdiutil", "verify", str(artifact)], check=True, timeout=120)
            subprocess.run(["/usr/bin/codesign", "--verify", "--verbose=2", str(artifact)], check=True, timeout=30)
            print("ILS_MACOS_ARM64_ACCEPTANCE_PASS artifact=" + artifact.name +
                  " sha256=" + str(result.get("sha256")), flush=True)
            raise SystemExit(0)
    time.sleep(5)
print("ILS_JOB_STILL_RUNNING; inspect existing job by ILS_JOB_ID; do not replay", flush=True)
raise SystemExit(2)
