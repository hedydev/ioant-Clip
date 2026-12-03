#!/usr/bin/env python3
"""Read only Clip extension registration metadata and its source files.
Never read history, tabs, cookies, credentials or other extension data.
"""
import base64, hashlib, json, pathlib, re, subprocess, plistlib, time
root=pathlib.Path(__file__).resolve().parents[1]
source=root/"BrowserExtension"
manifest=json.loads((source/"manifest.json").read_text())
identifier=hashlib.sha256(base64.b64decode(manifest["key"],validate=True)).hexdigest()[:32].translate(str.maketrans("0123456789abcdef","abcdefghijklmnop"))
files=("Popup/popup.html","Popup/popup.js","Popup/localization.js","Popup/popup.css","Background/connection.js")
support=pathlib.Path.home()/"Library/Application Support"
print("SOURCE_VERSION",manifest["version"],"EXTENSION_ID",identifier,flush=True)
for browser,dir_name,app_name in (("Chrome","Google/Chrome","Google Chrome"),("Edge","Microsoft Edge","Microsoft Edge")):
    folder=support/dir_name
    app=pathlib.Path("/Applications")/(app_name+".app")
    if app.is_dir():
        info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
        print("BROWSER_VERSION",browser,info.get("CFBundleShortVersionString"),flush=True)
    found=0
    try: profiles=sorted(folder.iterdir()) if folder.is_dir() else []
    except PermissionError:
        print('REGISTRATION_ACCESS_DENIED',browser,flush=True)
        continue
    for profile in profiles:
        if not re.fullmatch(r"Default|Profile [0-9]+",profile.name) or profile.is_symlink():continue
        for name in ("Preferences","Secure Preferences"):
            path=profile/name
            if not path.is_file() or path.is_symlink():continue
            try:entry=json.loads(path.read_text()).get("extensions",{}).get("settings",{}).get(identifier)
            except (OSError,ValueError,AttributeError):continue
            if not isinstance(entry,dict):continue
            found+=1
            raw=entry.get("path")
            actual=pathlib.Path(raw) if isinstance(raw,str) else None
            if actual and not actual.is_absolute():actual=profile/"Extensions"/actual
            cached=entry.get("manifest",{})
            if not isinstance(cached,dict):cached={}
            result={"browser":browser,"profile":profile.name,"registration":name,
                    "cached_version":cached.get("version"),"cached_popup":cached.get("action",{}).get("default_popup"),
                    "state":entry.get("state"),"location":entry.get("location"),"source_path":bool(actual and actual.resolve()==source.resolve()),
                    "source_version":None,"popup_files_match":False}
            if actual and actual.is_dir():
                try:
                    current=json.loads((actual/"manifest.json").read_text())
                    result["source_version"]=current.get("version")
                    result["popup_files_match"]=all((actual/f).is_file() and (actual/f).read_bytes()==(source/f).read_bytes() for f in files)
                except (OSError,ValueError):pass
            print("REGISTRATION",json.dumps(result,ensure_ascii=False),flush=True)
    print("REGISTRATION_COUNT",browser,found,flush=True)
# Check the current embedded Safari extension, not user browsing data.
r=subprocess.run(["/usr/bin/pluginkit","-mAvvv","-i","com.ioant.clip.macos.safari"],capture_output=True,text=True,timeout=12)
print("SAFARI_REGISTRY",r.stdout.strip()[:1500],flush=True)
cache=pathlib.Path("/Volumes/LunaDrive/DeveloperCache/projects/ioant-clip/DerivedData")
for base in (cache,root/"DerivedData"):
    app=base/"CloudKitCaptureExtensions/macOS/Build/Products/Debug/ioant-Clip-macOS.app"
    if not app.is_dir():continue
    for ext in (app/"Contents/PlugIns").glob("*.appex"):
        m=ext/"Contents/Resources/manifest.json"
        if not m.is_file():continue
        print("SAFARI_EMBEDDED",json.loads(m.read_text()).get("version"),"registered",str(ext) in r.stdout,flush=True)
print("READ_ONLY_REGISTRATION_PASS",flush=True)
