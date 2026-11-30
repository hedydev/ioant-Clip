"""Read only the specified failed Clip ILS job and matching exported iOS build evidence."""
import pathlib, re, subprocess, plistlib, zipfile, tempfile, shutil
root=pathlib.Path.home()/"Documents/workspace/ioant-localservice/.localservice/builds"
mac=root/"cb22a8abdbaf831459b3432695806e37/output/xcodebuild.log"
if mac.is_file():
    lines=mac.read_text(errors="replace").splitlines()
    matches=[(i,l) for i,l in enumerate(lines) if re.search(r"error:|fatal error:|\*\* BUILD FAILED \*\*|Signing for|No profiles for",l,re.I)]
    print("Mac log matched error lines:",len(matches),flush=True)
    for i,l in matches[:18]: print(f"{i+1}: {l[:700]}",flush=True)
    if not matches: print("\n".join(lines[-18:]),flush=True)
else: print("Specified Mac log missing",flush=True)
def inspect_ipa(path):
    print("iOS matching IPA",path.name,"job",path.parent.name,flush=True)
    with zipfile.ZipFile(path) as z:
        infos=[n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info.plist",n)]
        if len(infos)!=1: return
        info=plistlib.loads(z.read(infos[0]))
        if info.get("CFBundleIdentifier")!="com.ioant.clip.ios" or str(info.get("CFBundleVersion"))!="258": return
        print("IPA bundle version/build",info.get("CFBundleShortVersionString"),info.get("CFBundleVersion"),"declared CloudKit",info.get("ClipCloudKitEnvironment"),flush=True)
        prefix=infos[0].rsplit("/",1)[0]
        with tempfile.TemporaryDirectory(prefix="clip-ils-diagnose-") as temp:
            tmp=pathlib.Path(temp)
            # Inspect the exact embedded provisioning file only; no application execution.
            p=tmp/"embedded.mobileprovision";p.write_bytes(z.read(prefix+"/embedded.mobileprovision"))
            result=subprocess.run(["/usr/bin/security","cms","-D","-i",str(p)],capture_output=True,check=True,timeout=15)
            e=plistlib.loads(result.stdout).get("Entitlements",{})
            print("IPA profile CloudKit entitlement",e.get("com.apple.developer.icloud-container-environment"),"get-task-allow",e.get("get-task-allow"),flush=True)
            exe=tmp/"clip-executable";exe.write_bytes(z.read(prefix+"/"+info["CFBundleExecutable"]))
            result=subprocess.run(["/usr/bin/codesign","-d","--entitlements",":-",str(exe)],capture_output=True,check=True,timeout=15)
            e=plistlib.loads(result.stdout)
            print("IPA actual signed CloudKit entitlement",e.get("com.apple.developer.icloud-container-environment"),flush=True)
for p in sorted(root.glob("*/output/ioant-Clip-0.1.0-258-adhoc.ipa")):
    inspect_ipa(p)
print("Xcode local export help (relevant excerpt)",flush=True)
p=subprocess.run(["/usr/bin/xcodebuild","-help"],capture_output=True,text=True,timeout=20)
s=(p.stdout+"\n"+p.stderr).splitlines()
for i,l in enumerate(s):
    if l.strip().startswith("iCloudContainerEnvironment") or l.strip().startswith("method :"):
        print("\n".join(s[i:i+4]),flush=True)
