"""Read-only inventory of Clip application bundles and installed popup resources.
Never boot, install, launch, stop or modify an application or simulator.
"""
import json, pathlib, plistlib, subprocess
root = pathlib.Path(__file__).resolve().parents[1]
source = root / "BrowserExtension"
expected = json.loads((source/"manifest.json").read_text())["version"]
print("Expected extension", expected, "source", subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip(), flush=True)
def read_info(app):
    path = app / ("Contents/Info.plist" if (app/"Contents").is_dir() else "Info.plist")
    return plistlib.loads(path.read_bytes())
def report(app, label):
    try:
        info = read_info(app)
        base = app/"Contents" if (app/"Contents").is_dir() else app
        print(label, "bundle", info.get("CFBundleIdentifier"), "version", info.get("CFBundleShortVersionString"), "build", info.get("CFBundleVersion"), "path", app, flush=True)
        found = False
        for ext in (base/"PlugIns").glob("*.appex"):
            if not read_info(ext).get("CFBundleIdentifier","").endswith(".safari"): continue
            found = True
            resources = ext/"Contents/Resources" if (ext/"Contents").is_dir() else ext
            manifest = json.loads((resources/"manifest.json").read_text())
            matches = all((resources/path).is_file() and (resources/path).read_bytes() == (source/path).read_bytes() for path in ("Popup/popup.html","Popup/popup.css"))
            print("  Safari extension", manifest.get("version"), "popup HTML/CSS equal current source", matches, flush=True)
        if not found: print("  Safari extension absent", flush=True)
    except (OSError, ValueError, TypeError) as e:
        print(label, "bundle inspection unavailable", type(e).__name__, flush=True)
seen = set()
for line in subprocess.check_output(["/bin/ps","-ww","-axo","pid=,comm="],text=True).splitlines():
    fields = line.strip().split(None,1)
    if len(fields)!=2: continue
    pid, command = fields
    marker = ".app/Contents/MacOS/"
    if marker not in command or "ioant-" not in command.lower(): continue
    path = pathlib.Path(command.split(marker,1)[0]+".app")
    try:
        if read_info(path).get("CFBundleIdentifier") not in ("com.ioant.clip.macos","com.ioant.note.macos"): continue
    except (OSError, ValueError): continue
    seen.add(path.resolve()); report(path,"Mac running PID "+pid)
for relative in ("ioant-Clip/NativeMessaging/config.json","ioant-Note/NativeMessaging/config.json"):
    config=pathlib.Path.home()/"Library/Application Support"/relative
    try:
        path=pathlib.Path(json.loads(config.read_text())["app_path"])
        if path.resolve() not in seen:
            report(path,"Mac native host target (not observed running)")
            seen.add(path.resolve())
    except (OSError, ValueError, KeyError, TypeError): pass
if not seen: print("Mac: no running Clip bundle or native host target found",flush=True)
def sim(*args):
    return subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,timeout=12)
devices=json.loads(sim("list","-j","devices","available").stdout)["devices"]
for runtime, group in devices.items():
    for device in group:
        name=device["name"]
        if not name.startswith(("iPhone","iPad")) and "Clip" not in name: continue
        udid=device["udid"]; state=device["state"]
        label=f"{name} ({state}, {runtime.rsplit('.',1)[-1]})"
        data=pathlib.Path(device.get("dataPath") or pathlib.Path.home()/"Library/Developer/CoreSimulator/Devices"/udid/"data")
        # Inspect only application bundles, not app data, even on shutdown devices.
        parent=data/"Containers/Bundle/Application"
        if not parent.is_dir():
            print(label,"no readable app bundle directory",flush=True); continue
        found=False
        for path in parent.glob("*/*.app"):
            try: bundle=read_info(path).get("CFBundleIdentifier","")
            except (OSError,ValueError): continue
            if bundle not in ("com.ioant.clip.ios","com.ioant.note.ios"): continue
            found=True; report(path,label)
        if not found: print(label,"no daily Clip bundle found",flush=True)
