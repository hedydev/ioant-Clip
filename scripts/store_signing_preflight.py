#!/usr/bin/env python3
"""Production signing configuration and artifact metadata helpers. No Apple portal mutations."""
import argparse
import datetime
import hashlib
import json
import pathlib
import plistlib
import re
import subprocess
from store_cloudkit_authorization import permits_cloudkit

IDS = {
    "macos": ("com.ioant.clip", "com.ioant.clip.store.macos.safari", "com.ioant.clip.store.macos.share"),
    "ios": ("com.ioant.clip", "com.ioant.clip.store.ios.safari", "com.ioant.clip.store.ios.share"),
}
GROUP = "group.com.ioant.clip"
CONTAINER = "iCloud.com.ioant.clip"

def installer_identity(team, raw):
    matches = set()
    for line in raw.splitlines():
        m = re.match(r'^\s*\d+\)\s+[0-9A-Fa-f]{40}\s+"([^"]+)"', line)
        if m and m[1].startswith(("Mac Installer Distribution:", "3rd Party Mac Developer Installer:")) and m[1].endswith("("+team+")"):
            matches.add(m[1])
    if len(matches) != 1:
        raise RuntimeError("Exactly one matching Mac installer identity required; select/review existing certificates")
    return matches.pop()

def distribution_identities(raw, team, platform):
    prefixes=("Apple Distribution:", "3rd Party Mac Developer Application:") if platform=="macos" else ("Apple Distribution:",)
    found={}
    for line in raw.splitlines():
        m=re.match(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"', line)
        if m and m[2].startswith(prefixes) and m[2].endswith("("+team+")"):
            found[m[1].upper()]=m[2]
    return found

def signing_plan(profiles, team, platform, now, identities, expected_name=None, expected_fingerprint=None):
    if expected_fingerprint and not re.fullmatch(r"[0-9A-Fa-f]{40}",expected_fingerprint): raise RuntimeError("Invalid exact signing fingerprint")
    if expected_fingerprint: identities={k:v for k,v in identities.items() if k==expected_fingerprint.upper()}
    eligible={}
    for bundle in IDS[platform]:
        rows=[]
        for p in profiles:
            if not profile_matches(p,team,bundle,platform,now): continue
            uuid=p.get("UUID","")
            if not re.fullmatch(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}",uuid): continue
            for cert in p.get("DeveloperCertificates",[]):
                if not isinstance(cert,bytes): continue
                fingerprint=hashlib.sha1(cert).hexdigest().upper()
                if fingerprint in identities and (not expected_name or identities[fingerprint]==expected_name):
                    rows.append((fingerprint,uuid,p["ExpirationDate"]))
        if not rows: raise RuntimeError("No profile matches a local distribution certificate for "+bundle)
        eligible[bundle]=rows
    common=set.intersection(*({r[0] for r in rows} for rows in eligible.values()))
    if len(common)!=1: raise RuntimeError("Exactly one common local distribution certificate required for all "+platform+" targets")
    identity=common.pop()
    return {"team":team,"platform":platform,"identity":identities[identity],"fingerprint":identity,
            "profiles":{bundle:max((r for r in rows if r[0]==identity),key=lambda r:(r[2],r[1]))[1] for bundle,rows in eligible.items()}}

def local_signing_plan(team, platform, identity=None, fingerprint=None):
    profiles,skipped=load_local_profiles()
    raw=subprocess.run(["/usr/bin/security","find-identity","-v","-p","codesigning"],capture_output=True,text=True,check=True,timeout=30).stdout
    return signing_plan(profiles,team,platform,datetime.datetime.now(datetime.timezone.utc),distribution_identities(raw,team,platform),identity,fingerprint)

def apply_signing_plan(spec, plan):
    platform="macOS" if plan["platform"]=="macos" else "iOS"
    seen=set()
    for target in spec["targets"].values():
        if target["platform"]!=platform: continue
        settings=target["settings"]["base"]
        bundle=settings["PRODUCT_BUNDLE_IDENTIFIER"]
        if bundle not in plan["profiles"] or bundle in seen: raise RuntimeError("Unexpected Store target "+bundle)
        seen.add(bundle)
        settings.update({"CODE_SIGN_STYLE":"Manual","CODE_SIGN_IDENTITY":plan["fingerprint"],
                         "PROVISIONING_PROFILE_SPECIFIER":plan["profiles"][bundle],"REGISTER_APP_GROUPS":"NO"})
    if seen!=set(plan["profiles"]): raise RuntimeError("Missing planned Store targets")
    return spec

def export_options(team, identity, installer, plan=None):
    result = {"method":"app-store-connect", "destination":"export", "signingStyle":"automatic",
              "signingCertificate":identity, "teamID":team, "iCloudContainerEnvironment":"Production",
              "manageAppVersionAndBuildNumber":False, "stripSwiftSymbols":True}
    if plan:
        if plan["team"]!=team or plan["identity"]!=identity: raise RuntimeError("Export signing plan mismatch")
        result.update({"signingStyle":"manual","signingCertificate":plan["fingerprint"],"provisioningProfiles":plan["profiles"]})
    if installer:
        result["installerSigningCertificate"] = installer
    return result

def profile_matches(profile, team, bundle, platform, now):
    e = profile.get("Entitlements", {})
    expiry = profile.get("ExpirationDate")
    if not expiry or expiry.replace(tzinfo=datetime.timezone.utc) <= now: return False
    if team not in profile.get("TeamIdentifier", []): return False
    if profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices"): return False
    if e.get("get-task-allow") or e.get("com.apple.security.get-task-allow"): return False
    identifier = e.get("com.apple.application-identifier" if platform=="macos" else "application-identifier")
    if identifier != team+"."+bundle: return False
    platforms = {str(p).lower() for p in profile.get("Platform", [])}
    if not (platforms & ({"osx","macos"} if platform=="macos" else {"ios"})): return False
    if GROUP not in e.get("com.apple.security.application-groups", []): return False
    if bundle=="com.ioant.clip":
        env = e.get("com.apple.developer.icloud-container-environment")
        return CONTAINER in e.get("com.apple.developer.icloud-container-identifiers",[]) and permits_cloudkit(e.get("com.apple.developer.icloud-services")) and (env=="Production" or isinstance(env,list) and "Production" in env)
    return not any(k.startswith("com.apple.developer.icloud-") for k in e)

def load_local_profiles():
    roots = [pathlib.Path.home()/"Library/Developer/Xcode/UserData/Provisioning Profiles", pathlib.Path.home()/"Library/MobileDevice/Provisioning Profiles"]
    profiles = {}
    skipped = 0
    for root in roots:
        for path in sorted(root.glob("*")):
            if path.suffix not in (".mobileprovision",".provisionprofile") or not path.is_file(): continue
            try:
                raw = subprocess.run(["/usr/bin/security","cms","-D","-i",str(path)],capture_output=True,check=True,timeout=10).stdout
                p = plistlib.loads(raw)
                profiles[p.get("UUID",str(path))] = p
            except Exception: skipped += 1
    return tuple(profiles.values()), skipped

def matching_profile_counts(profiles, team, platform, now):
    return {bundle: sum(profile_matches(p, team, bundle, platform, now) for p in profiles)
            for bundle in IDS[platform]}

def require_profiles(team, platform):
    profiles, skipped = load_local_profiles()
    counts = matching_profile_counts(profiles, team, platform, datetime.datetime.now(datetime.timezone.utc))
    missing = [bundle for bundle, count in counts.items() if count == 0]
    if missing:
        raise RuntimeError("Missing matching local App Store profiles for " + platform + ": " + ", ".join(missing)
                           + f"; unreadable profiles={skipped}. Install matching distribution profiles before retrying.")
    print(f"Local Store profile preflight passed for {platform}; final signature verification still required.")

def inventory(team):
    profiles, skipped = load_local_profiles()
    now = datetime.datetime.now(datetime.timezone.utc)
    for platform in IDS:
        for bundle, count in matching_profile_counts(profiles, team, platform, now).items():
            print(f"{platform} {bundle}: matching local Store profiles={count}")
    # Report only Clip main-app authorization fields, not CMS blobs or keys.
    for profile in profiles:
        e = profile.get("Entitlements", {})
        if team not in profile.get("TeamIdentifier", []): continue
        if not any(e.get(k)==team+".com.ioant.clip" for k in ("application-identifier","com.apple.application-identifier")): continue
        expiry = profile.get("ExpirationDate")
        if not expiry or expiry.replace(tzinfo=datetime.timezone.utc)<=now: continue
        if profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices") or e.get("get-task-allow") or e.get("com.apple.security.get-task-allow"): continue
        print("CLIP_STORE_MAIN_AUTHORIZATION "+json.dumps({
            "platform":profile.get("Platform",[]),
            "clip_group":GROUP in e.get("com.apple.security.application-groups",[]),
            "clip_container":CONTAINER in e.get("com.apple.developer.icloud-container-identifiers",[]),
            "icloud_services":e.get("com.apple.developer.icloud-services"),
            "icloud_environment":e.get("com.apple.developer.icloud-container-environment"),
            "icloud_entitlement_keys":sorted(k for k in e if k.startswith("com.apple.developer.icloud-"))
        },sort_keys=True))
    print(f"Profiles unreadable={skipped}; inventory only, no signing or portal verification")

def find_app(root, platform):
    expected = "ioant-Clip-macOS.app" if platform=="macos" else "ioant-Clip-iOS.app"
    matches = [p for p in root.rglob(expected) if p.is_dir() and not p.is_symlink()]
    if len(matches)!=1: raise RuntimeError("Expected one exported Clip app")
    return matches[0]

def write_result(path,artifact,platform,version,build,commerce_validation=False):
    if commerce_validation and path.name!="commerce-validation-result.json": raise RuntimeError("Commerce validation must not emit a standard ILS result")
    artifact=artifact.resolve(strict=True)
    if not artifact.is_file() or not artifact.is_relative_to(path.parent.resolve()) or artifact.stat().st_size==0: raise RuntimeError("Artifact must be a nonempty file inside ILS output")
    if artifact.suffix != (".pkg" if platform=="macos" else ".ipa"): raise RuntimeError("Unexpected artifact suffix")
    digest=hashlib.sha256()
    with artifact.open("rb") as f:
        for chunk in iter(lambda: f.read(1024*1024), b""):
            digest.update(chunk)
    sha=digest.hexdigest()
    result={"schema_version":1,"status":"succeeded","lane":platform+"-appstore","platform":platform,
            "architecture":"arm64","version":version,"build":build,"bundle_id":"com.ioant.clip",
            "distribution":"app-store-connect","environment":"Production","artifact":str(artifact),"sha256":sha}
    if commerce_validation:
        result.update({"commerce_validation":True,"publication_allowed":False,"store_product_id":"com.ioant.clip.pro.lifetime"})
    temp=path.with_suffix(".tmp")
    with temp.open("x") as f: json.dump(result,f,indent=2)
    temp.replace(path)

def main():
    p=argparse.ArgumentParser()
    action=p.add_mutually_exclusive_group(required=True)
    action.add_argument("--installer-team")
    action.add_argument("--inventory-team")
    action.add_argument("--require-profiles", metavar="TEAM")
    action.add_argument("--write-options",type=pathlib.Path)
    action.add_argument("--find-app",type=pathlib.Path)
    action.add_argument("--write-signing-plan",type=pathlib.Path)
    action.add_argument("--apply-signing-plan",type=pathlib.Path)
    action.add_argument("--write-result",type=pathlib.Path)
    p.add_argument("--team")
    p.add_argument("--plan",type=pathlib.Path)
    p.add_argument("--identity")
    p.add_argument("--fingerprint")
    p.add_argument("--installer")
    p.add_argument("--platform",choices=IDS)
    p.add_argument("--artifact",type=pathlib.Path)
    p.add_argument("--version")
    p.add_argument("--build")
    p.add_argument("--commerce-validation",action="store_true")
    a=p.parse_args()
    if a.installer_team:
        raw=subprocess.run(["/usr/bin/security","find-identity","-v","-p","basic"],capture_output=True,text=True,check=True,timeout=30).stdout
        print(installer_identity(a.installer_team,raw))
    elif a.inventory_team: inventory(a.inventory_team)
    elif a.require_profiles:
        if not a.platform: p.error("--require-profiles requires --platform")
        try: require_profiles(a.require_profiles, a.platform)
        except RuntimeError as exc: p.exit(1, f"ERROR: {exc}\n")
    elif a.write_signing_plan:
        plan=local_signing_plan(a.team,a.platform,a.identity,a.fingerprint)
        with a.write_signing_plan.open("x") as f: json.dump(plan,f,indent=2)
        print("Selected exact common distribution certificate and three Store profiles")
    elif a.apply_signing_plan:
        spec=json.loads(a.apply_signing_plan.read_text())
        plan=json.loads(a.plan.read_text())
        a.apply_signing_plan.write_text(json.dumps(apply_signing_plan(spec,plan),indent=2))
    elif a.write_options:
        plan=json.loads(a.plan.read_text()) if a.plan else None
        with a.write_options.open("xb") as f: plistlib.dump(export_options(a.team,a.identity,a.installer,plan),f)
    elif a.find_app: print(find_app(a.find_app,a.platform))
    else: write_result(a.write_result,a.artifact,a.platform,a.version,a.build,a.commerce_validation)
if __name__=="__main__": main()
