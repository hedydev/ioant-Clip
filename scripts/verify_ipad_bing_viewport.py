#!/usr/bin/env python3
"""Native iPad acceptance: open only the reported Bing clip and read numeric viewport diagnostics."""
import json,pathlib,plistlib,re,sqlite3,subprocess,time
UDID="9709BD89-EB86-4F23-9776-1040742D0CFC"
BUNDLE="com.ioant.clip.ios"
def sim(*args,timeout=30,check=True):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,timeout=timeout,check=check)
root=pathlib.Path(sim("get_app_container",UDID,BUNDLE,"data").stdout.strip())/"Library/Application Support/ioant-Clip-V2"
with sqlite3.connect((root/"library-v2.sqlite3").as_uri()+"?mode=ro",uri=True,timeout=3) as conn:
    conn.execute("PRAGMA query_only=ON")
    row=conn.execute("SELECT id FROM clips WHERE title=? ORDER BY created DESC LIMIT 1",("Search - Microsoft Bing",)).fetchone()
assert row and re.fullmatch(r"[0-9a-fA-F-]{36}",row[0]),"Reported clip not found"
# This is a diagnostic launch of the already installed daily app. No uninstall,
# no capture creation, no change to the selected clip or its stored assets.
sim("terminate",UDID,BUNDLE,check=False)
launch=sim("launch",UDID,BUNDLE,"--clip-reader-geometry-probe",row[0],timeout=45).stdout
pid=int(launch.strip().rsplit(":",1)[1])
predicate=f'subsystem == "com.ioant.clip.reader.geometry" AND processIdentifier == {pid}'
latest=None
for _ in range(8):
    time.sleep(3)
    result=sim("spawn",UDID,"log","show","--last","2m","--style","json","--predicate",predicate,timeout=30)
    events=json.loads(result.stdout)
    samples=[]
    for item in events:
        msg=item.get("eventMessage","")
        m=re.search(r"CLIP_GEOMETRY coverage=([0-9.eE+\-]+) left=([0-9.eE+\-]+) native=([0-9.eE+\-]+) visual=([0-9.eE+\-]+) scale=([0-9.eE+\-]+) layout=([0-9.eE+\-]+)",msg)
        if m:samples.append(tuple(float(x) for x in m.groups()))
    if samples:
        latest=samples[-1]
        print("Native viewport metrics:",latest,flush=True)
        coverage,left,width,visual,scale,layout=latest
        if width>400 and 0.97<=coverage<=1.03 and abs(left)<=3:
            print("PASS: reported Bing clip fills actual iPad visual viewport",flush=True)
            break
else:
    raise SystemExit("Native iPad coverage not verified; latest="+str(latest))
