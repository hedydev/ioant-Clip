#!/usr/bin/env python3
"""Read-only Clip-specific crash evidence. No source media, user documents, or full logs."""
import json
import re
import time
from pathlib import Path
from datetime import datetime
home=Path.home()
roots=[("mac",home/"Library/Logs/DiagnosticReports"),("sim",home/"Library/Logs/DiagnosticReports/Retired")]
for udid in ("614FDA13-6198-452B-A6B2-94AA5591B30A","9709BD89-EB86-4F23-9776-1040742D0CFC"):
    roots.append(("sim",home/"Library/Developer/CoreSimulator/Devices"/udid/"data/Library/Logs/CrashReporter"))
found=[]
for label,root in roots:
    if not root.is_dir(): continue
    for file in root.glob("*"):
        if not re.match(r"(?i)ioant[-_]?clip",file.name) or file.suffix not in (".ips",".crash"): continue
        if time.time()-file.stat().st_mtime < 24*3600: found.append((file.stat().st_mtime,label,file))
for when,label,file in sorted(found,reverse=True)[:4]:
    print("CLIP_CRASH",label,datetime.fromtimestamp(when).isoformat(),file.name)
    try:
        raw=file.read_text(errors="replace")
        if file.suffix==".ips":
            header,body=raw.split("\n",1)
            report=json.loads(body)
            print("process",report.get("procName"),"exception",report.get("exception"),"termination",report.get("termination"))
            for field in ("asi","applicationSpecificInformation","lastExceptionBacktrace"):
                val=report.get(field)
                if val and field!="lastExceptionBacktrace": print(field,str(val)[:800])
            threads=report.get("threads",[])
            idx=report.get("faultingThread")
            frames=(threads[idx].get("frames",[]) if isinstance(idx,int) and idx<len(threads) else [])
            images=report.get("usedImages",[])
            for frame in frames[:30]:
                image=frame.get("imageIndex")
                name=images[image].get("name","") if isinstance(image,int) and image<len(images) else ""
                print("FRAME",name,frame.get("symbol",""),frame.get("imageOffset",""))
            if report.get("lastExceptionBacktrace"):
                for frame in report["lastExceptionBacktrace"][:12]:
                    print("EXCEPTION_FRAME",frame.get("symbol",""),frame.get("imageOffset",""))
        else:
            print(raw[:4500])
    except Exception as e: print("Parse issue",type(e).__name__)
if not found: print("No recent Clip-specific crash report in inspected locations")
