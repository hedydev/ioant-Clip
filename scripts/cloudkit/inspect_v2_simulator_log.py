"""Read only redacted account/entitlement diagnostics for the original V2 smoke."""
import collections,json,re,subprocess
UDID="614FDA13-6198-452B-A6B2-94AA5591B30A"
BUNDLE="com.ioant.clip.ios.simsmoke.v2"
def sim(*args,timeout=30):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,check=True,timeout=timeout).stdout
devices=json.loads(sim("list","-j","devices","booted"))["devices"]
if not any(d["udid"]==UDID and d["state"]=="Booted" for ds in devices.values() for d in ds):
    raise SystemExit("Original test simulator is not booted; no state changed")
print("Original test app present:",bool(sim("get_app_container",UDID,BUNDLE,"app").strip()),flush=True)
predicate='(process == "ioant-Clip-iOS" AND (subsystem CONTAINS[c] "cloudkit" OR eventMessage CONTAINS[c] "CKError")) OR ((process == "cloudd" OR process == "accountsd") AND eventMessage CONTAINS[c] "ioant.clip")'
raw=sim("spawn",UDID,"log","show","--last","1h","--style","json","--predicate",predicate,timeout=60)
events=json.loads(raw)
counts=collections.Counter()
codes=collections.Counter()
for row in events:
    msg=row.get("eventMessage","")
    for name,pattern in {"authentication":r"not authenticated|no account|not signed in|noaccount|invalid auth token","entitlement":r"not entitled|missing entitlement|bad container|badcontainer|invalid container|permission failure|not authorized","network":r"network unavailable|network failure|timed out|not connected to the internet","unavailable":r"temporarily unavailable|couldNotDetermine|service unavailable"}.items():
        if re.search(pattern,msg,re.I): counts[name]+=1
    for code in re.findall(r"(?:CKErrorDomain|CKInternalErrorDomain)\s*(?:Code\s*=\s*|:?\s+)(\d{1,5})\b",msg): codes[code]+=1
print("Redacted CloudKit events:",len(events),"classifications:",dict(counts),"numeric codes:",dict(codes))
