#!/usr/bin/env python3
"""Produce real Clip iPhone screenshots using only a new disposable simulator and synthetic data."""
import argparse, hashlib, json, os, pathlib, plistlib, sqlite3, struct, subprocess, time, uuid
from commerce_simulator import select_pair, inventory, valid_uuid

ROOT=pathlib.Path(__file__).resolve().parents[1]
CACHE=pathlib.Path("/Volumes/LunaDrive/DeveloperCache")
DERIVED=CACHE/"projects/ioant-clip/DerivedData" if CACHE.is_dir() and os.access(CACHE,os.W_OK) else ROOT/"DerivedData"
# Require a freshly built, separately staged app rather than using a stale daily build.
APP=None
EXPECTED_VERSION=None
EXPECTED_BUILD=None
EXPECTED_COMMIT=None
BUNDLE="com.ioant.clip.ios"
GROUP="group.com.ioant.clip"
DAILY={"614FDA13-6198-452B-A6B2-94AA5591B30A","9709BD89-EB86-4F23-9776-1040742D0CFC"}
RUN=uuid.uuid4().hex[:12]
NAME="Clip-Marketing-Only-"+RUN
OUTPUT=ROOT/"Website/dist/product-screenshots"/RUN
LANGUAGES=("en","zh-Hans","zh-Hant","ja","ko")
def log(*args):print(*args,flush=True)
def sim(*args,timeout=30):
    p=subprocess.run(["/usr/bin/xcrun","simctl",*args],capture_output=True,text=True,timeout=timeout)
    if p.returncode:raise RuntimeError("simctl "+args[0]+" failed: "+p.stderr.strip()[-500:])
    return p.stdout.strip()
def verify_owned(udid):
    assert valid_uuid(udid) and udid.upper() not in DAILY
    matches=[d for ds in inventory()["devices"].values() for d in ds if d["udid"].upper()==udid.upper()]
    assert len(matches)==1 and matches[0]["name"]==NAME
    return matches[0]
def verify_app(path):
    info=plistlib.loads((path/"Info.plist").read_bytes())
    assert info["CFBundleIdentifier"]==BUNDLE and info.get("ClipCloudKitDevelopment")=="YES"
    assert info.get("CFBundleShortVersionString")==EXPECTED_VERSION
    assert info.get("CFBundleVersion")==EXPECTED_BUILD
    assert info.get("ClipCloudKitSmoke")=="NO" and info.get("ClipCloudKitUIReview")=="NO"
    assert not info.get("ClipStoreProductID")
    assert "iPhoneSimulator" in info.get("CFBundleSupportedPlatforms",[])
    for l in LANGUAGES:
        assert (path/"guide"/(l+".html")).read_bytes()==(ROOT/"Website/guide"/(l+".html")).read_bytes()
    return info
def verify_device_path(path,udid):
    path=path.resolve()
    assert udid.upper() in [p.upper() for p in path.parts]
    assert path.is_dir() and not path.is_symlink()
    return path
# All text and inline graphics below are original, synthetic content prepared for demonstration.
STYLE='font-family: -apple-system, system-ui, sans-serif; color: #263c34; font-size: 15px; line-height: 1.6;'
def capture(title,body,text):
    return {"version":1,"title":title,"sourceURL":"https://example.com/clip-demo","mode":"selection","html":'<div style="'+STYLE+'">'+body+'</div>',"text":text,"truncated":False}
samples=[
("reading-notes",capture("Reading notes",'<h2 style="font-size:24px;color:#493878;margin:0 0 12px">Reading notes</h2><p><strong>Keep the original context.</strong> Save a useful passage, its formatting, and its source together.</p><blockquote style="border-left:3px solid #82ae94;padding:6px 12px;margin:16px 0;color:#436853;background:#edf5ef">Collect the details you want to revisit.</blockquote><p><span style="background:#f4e9bc">Highlight key ideas</span> and return to them offline.</p>',"Keep the original context. Collect the details you want to revisit.")),
("structured-content",capture("Project reference",'<h2 style="font-size:24px;color:#254f3b;margin:0 0 12px">Project reference</h2><p>Keep structured information in a reusable clip.</p><table style="border-collapse:collapse;width:100%;font-size:13px"><thead><tr style="background:#e6f0e9"><th style="border:1px solid #c8d8cc;padding:9px;text-align:left">Capture</th><th style="border:1px solid #c8d8cc;padding:9px;text-align:left">Format</th></tr></thead><tbody><tr><td style="border:1px solid #c8d8cc;padding:9px">Selected text</td><td style="border:1px solid #c8d8cc;padding:9px">Rich text</td></tr><tr><td style="border:1px solid #c8d8cc;padding:9px">Reference diagram</td><td style="border:1px solid #c8d8cc;padding:9px">SVG</td></tr></tbody></table><pre style="padding:12px;background:#eef4f1;border-radius:7px;font-size:13px">const clip = { saved: true };</pre>',"Project reference. Capture / Format. Selected text / Rich text. Reference diagram / SVG.")),
("rich-content",capture("Capture workflow",'<h2 style="font-size:24px;color:#254f3b;margin:0 0 12px">Capture workflow</h2><p><strong>Copy. Save. Organize.</strong> Keep text, formatting and diagrams together in one place.</p><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 136" width="100%" style="display:block;background:#f0f6f2;border-radius:10px;margin:16px 0"><g fill="#fff" stroke="#81a78e"><rect x="10" y="14" width="82" height="40" rx="8"/><rect x="109" y="14" width="82" height="40" rx="8"/><rect x="208" y="14" width="82" height="40" rx="8"/><rect x="109" y="91" width="82" height="34" rx="8"/></g><g font-size="13" font-family="system-ui,sans-serif" text-anchor="middle" fill="#315844"><text x="51" y="39">Copy</text><text x="150" y="39">Save</text><text x="249" y="39">Organize</text><text x="150" y="113">Library</text></g><g fill="none" stroke="#81a78e" stroke-width="1.5"><path d="M92 34h17m-5-4 5 4-5 4m87-4h17m-5-4 5 4-5 4M150 54v37m-4-5 4 5 4-5"/></g></svg><p>Preserve <span style="background:#f6eac1">important details</span> and keep a reference to the original source.</p><table style="border-collapse:collapse;width:100%;font-size:13px"><tr><th style="background:#e6f0e9;border:1px solid #d6e4d9;padding:8px;text-align:left">Content</th><th style="background:#e6f0e9;border:1px solid #d6e4d9;padding:8px;text-align:left">Preserved</th></tr><tr><td style="border:1px solid #d6e4d9;padding:8px">Text and style</td><td style="border:1px solid #d6e4d9;padding:8px">Rich content</td></tr></table>',"Capture workflow. Copy. Save. Organize. Preserve important details."))]
def db_ids(db):
    if not db.is_file():return None
    try:
        with sqlite3.connect(db.as_uri()+"?mode=ro",uri=True,timeout=2) as conn:
            ids={r[0].upper() for r in conn.execute("SELECT id FROM clips")}
            assert conn.execute("SELECT COUNT(*) FROM cloud_active_account").fetchone()[0]==0
            return ids
    except sqlite3.OperationalError:return None
def wait_ids(db,expected,timeout=30):
    for _ in range(timeout):
        ids=db_ids(db)
        if ids==expected:return
        if ids is not None and not ids.issubset(expected):raise RuntimeError("Unexpected library data; screenshot refused")
        time.sleep(1)
    raise RuntimeError("Fixture import not verified")
def png_info(path):
    data=path.read_bytes()
    assert len(data)>20000 and data[:8]==b"\x89PNG\r\n\x1a\n" and data[12:16]==b"IHDR"
    w,h=struct.unpack(">II",data[16:24])
    assert w>=900 and h>=1500 and w<h
    return {"name":path.name,"width":w,"height":h,"bytes":len(data),"sha256":hashlib.sha256(data).hexdigest()}
def main():
    global APP, EXPECTED_VERSION, EXPECTED_BUILD, EXPECTED_COMMIT, OUTPUT
    p=argparse.ArgumentParser()
    p.add_argument("--app",required=True,type=pathlib.Path)
    p.add_argument("--version",required=True)
    p.add_argument("--build",required=True)
    p.add_argument("--commit",required=True)
    p.add_argument("--output",required=True,type=pathlib.Path)
    a=p.parse_args()
    APP=a.app.resolve(); EXPECTED_VERSION=a.version; EXPECTED_BUILD=a.build; EXPECTED_COMMIT=a.commit
    OUTPUT=a.output.resolve()
    current=subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip()
    if current!=EXPECTED_COMMIT:
        subprocess.run(["git","merge-base","--is-ancestor",EXPECTED_COMMIT,current],cwd=ROOT,check=True)
        changed=set(subprocess.check_output(["git","diff","--name-only",EXPECTED_COMMIT,current],cwd=ROOT,text=True).splitlines())
        assert changed <= {"scripts/capture-marketing-iphone.py","scripts/recover-marketing-iphone-485.py",".openclaw/tasks/clip-marketing-iphone-recovery.json"},changed
    assert APP.is_dir() and APP.name=="ioant-Clip-iOS.app"
    assert not OUTPUT.exists() and OUTPUT.parent.is_dir()
    info=verify_app(APP)
    subprocess.run(["/usr/bin/codesign","--verify","--deep","--strict",str(APP)],check=True,timeout=45)
    kind,runtime=select_pair(inventory())
    assert not any(d["name"]==NAME for ds in inventory()["devices"].values() for d in ds)
    udid=None;owned=False
    try:
        new=sim("create",NAME,kind,runtime,timeout=45)
        assert valid_uuid(new) and new.upper() not in DAILY
        udid=new.upper()
        verify_owned(udid);owned=True
        log("ISOLATED_CREATED",NAME,udid)
        sim("boot",udid,timeout=45)
        sim("bootstatus",udid,"-b",timeout=150)
        verify_owned(udid)
        log("BOOT_PASS")
        sim("install",udid,str(APP),timeout=90)
        installed=verify_device_path(pathlib.Path(sim("get_app_container",udid,BUNDLE,"app")),udid)
        verify_app(installed)
        data=verify_device_path(pathlib.Path(sim("get_app_container",udid,BUNDLE,"data")),udid)
        group=verify_device_path(pathlib.Path(sim("get_app_container",udid,BUNDLE,GROUP)),udid)
        assert data!=group
        db=data/"Library/Application Support/ioant-Clip-V2/library-v2.sqlite3"
        inbox=group/"CaptureInbox"
        assert not db.exists() and not inbox.exists()
        sim("ui",udid,"appearance","light")
        sim("status_bar",udid,"override","--time","9:41","--dataNetwork","wifi","--wifiMode","active","--wifiBars","3","--cellularMode","active","--cellularBars","4","--batteryState","discharging","--batteryLevel","100")
        # Launch on the newly created device, with deterministic locale only there.
        result=sim("launch",udid,BUNDLE,"-AppleLanguages","(en)","-AppleLocale","en_US",timeout=45)
        log("CLIP_LAUNCHED",result)
        wait_ids(db,set())
        inbox.mkdir(mode=0o700,exist_ok=True)
        assert inbox.is_dir() and not inbox.is_symlink() and not list(inbox.iterdir())
        OUTPUT.mkdir(parents=True,exist_ok=False)
        expected=set();screens=[]
        for name,fixture in samples:
            key=str(uuid.uuid4()).upper()
            target=inbox/(key+".json")
            with target.open("x") as f:json.dump(fixture,f,ensure_ascii=False)
            expected.add(key)
            wait_ids(db,expected)
            assert not target.exists()
            time.sleep(3)
            # No desktop screenshots: only pixels of the new simulator.
            dest=OUTPUT/(name+".png")
            sim("io",udid,"screenshot",str(dest),timeout=30)
            meta=png_info(dest)
            screens.append(meta);log("SCREENSHOT_CANDIDATE",json.dumps(meta))
        assert db_ids(db)==expected
        assert len({s["sha256"] for s in screens})==len(screens)
        receipt={"kind":"actual simulator screenshot; original synthetic data; visual review pending","device":kind,"runtime":runtime,"appVersion":info.get("CFBundleShortVersionString"),"build":info.get("CFBundleVersion"),"sourceCommit":EXPECTED_COMMIT,"screenshots":screens,"fixtureCount":len(expected),"publicPublish":False}
        (OUTPUT/"manifest.json").write_text(json.dumps(receipt,indent=2)+"\n")
        log("SCREENSHOT_CANDIDATES_READY",str(OUTPUT))
    finally:
        if owned:
            state=verify_owned(udid)["state"]
            if state=="Booted":sim("shutdown",udid,timeout=60)
            verify_owned(udid)
            sim("delete",udid,timeout=45)
            assert not any(d["udid"].upper()==udid for ds in inventory()["devices"].values() for d in ds)
            log("ONLY_OWNED_SIMULATOR_REMOVED",udid)
    log("MARKETING_SCREENSHOT_CAPTURE_PASS")
if __name__=="__main__":main()
