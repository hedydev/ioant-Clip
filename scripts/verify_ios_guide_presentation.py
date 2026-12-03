#!/usr/bin/env python3
"""Measure actual native guide content appearance on the two review simulators.
Does not set the user's viewed preference or touch any collection."""
import subprocess,time,re,json
BUNDLE="com.ioant.clip.ios"
DEVICES=[("iPhone","614FDA13-6198-452B-A6B2-94AA5591B30A"),("iPad","9709BD89-EB86-4F23-9776-1040742D0CFC")]
def sim(*args,check=True,timeout=45):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,check=check,timeout=timeout)
for name,udid in DEVICES:
    try:
        sim("terminate",udid,BUNDLE,check=False)
        result=sim("launch",udid,BUNDLE,"--clip-guide-presentation-probe")
        pid=int(result.stdout.strip().rsplit(":",1)[1])
        predicate=f'subsystem == "com.ioant.clip.guide" AND processIdentifier == {pid}'
        sample=None
        for _ in range(5):
            time.sleep(2)
            result=sim("spawn",udid,"log","show","--last","2m","--style","json","--predicate",predicate)
            for event in json.loads(result.stdout):
                match=re.search(r"CLIP_GUIDE_APPEARED_MS=([0-9.eE+\-]+)",event.get("eventMessage",""))
                if match: sample=float(match[1])
            if sample is not None: break
        assert sample is not None, f"{name}: no appearance metric"
        print(f"{name}: native guide onAppear {sample:.1f} ms after request",flush=True)
        assert 0<=sample<=1000,f"{name}: guide exceeded 1 second"
    finally:
        sim("terminate",udid,BUNDLE,check=False)
        sim("launch",udid,BUNDLE)
print("PASS: both native guide appearance callbacks within one second; normal launches restored")
