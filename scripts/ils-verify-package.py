#!/usr/bin/env python3
"""Verify a Clip ILS built application, including the embedded capture extensions.

No install, launch, private-key read, profile creation or Apple portal action.
"""
from __future__ import annotations
import pathlib
import hashlib
import json
import tempfile
import plistlib
import subprocess
import sys
from store_cloudkit_authorization import permits_cloudkit, claims_cloudkit

ROOT = pathlib.Path(__file__).resolve().parents[1]
CONTAINER = "iCloud.com.ioant.clip"
GROUP = "group.com.ioant.clip"
STORE_MODES = {"macos-appstore", "ios-appstore"}
PLATFORMS = {"macos-test", "ios-simulator", "ios-archive", "ios-adhoc"} | STORE_MODES


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*args):
    result = subprocess.run(args, capture_output=True, timeout=30)
    if result.returncode:
        raise RuntimeError("Verification command failed: " + str(args[0]))
    return result.stdout, result.stderr


def plist(path):
    return plistlib.loads(pathlib.Path(path).read_bytes())


def signature(path, team, expected_identity="", simulator=False):
    if simulator:
        run("/usr/bin/codesign", "--verify", "--strict", str(path))
        return {}
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(path))
    _, stderr = run("/usr/bin/codesign", "-dv", "--verbose=4", str(path))
    # codesign prints several Authority= lines (leaf, intermediate, root).
    # Preserve the first/leaf authority instead of overwriting with Apple Root.
    details = {}
    for row in stderr.decode("utf-8", "replace").splitlines():
        if "=" not in row:
            continue
        key, value = row.split("=", 1)
        details.setdefault(key, value)
    require(details.get("TeamIdentifier") == team, "Code-signing TeamIdentifier mismatch")
    if expected_identity:
        require(details.get("Authority") == expected_identity, "App is not signed by selected Apple signing identity")
    return details


def verify_store_identity(app, profile, plan, bundle):
    require(profile.get("UUID","").upper()==plan["profiles"][bundle].upper(),
            "Embedded provisioning profile differs from exact Store signing plan")
    require(any(hashlib.sha1(cert).hexdigest().upper()==plan["fingerprint"] for cert in profile.get("DeveloperCertificates",[])),
            "Embedded profile does not permit selected distribution certificate")
    with tempfile.TemporaryDirectory(prefix="clip-store-cert-") as tmp:
        prefix=str(pathlib.Path(tmp)/"leaf")
        run("/usr/bin/codesign","-d","--extract-certificates="+prefix,str(app))
        cert=pathlib.Path(prefix+"0")
        require(cert.is_file() and hashlib.sha1(cert.read_bytes()).hexdigest().upper()==plan["fingerprint"],
                "Signed leaf certificate differs from exact Store signing plan")

def entitlements(app):
    stdout, _ = run("/usr/bin/codesign", "-d", "--entitlements", ":-", str(app))
    return plistlib.loads(stdout)


def profile_of(app, mac):
    base = app / "Contents" if mac else app
    path = base / ("embedded.provisionprofile" if mac else "embedded.mobileprovision")
    require(path.is_file(), "Signed app/extension has no embedded provisioning profile")
    stdout, _ = run("/usr/bin/security", "cms", "-D", "-i", str(path))
    return plistlib.loads(stdout)


def authorized_group(app, mac, team):
    profile = profile_of(app, mac)
    require(team in profile.get("TeamIdentifier", []), "Provisioning profile TeamIdentifier mismatch")
    groups = profile.get("Entitlements", {}).get("com.apple.security.application-groups", [])
    require(GROUP in groups, "Provisioning profile does not authorize Clip App Group")
    return profile


def verify_arm64(executable):
    require(executable.is_file(), "Missing executable: " + str(executable))
    archs = run("/usr/bin/lipo", "-archs", str(executable))[0].decode().split()
    require(archs == ["arm64"],
            "Expected arm64-only executable: " + executable.name +
            "; actual architectures: " + (" ".join(archs) or "(none)"))
    print("Verified arm64 executable:", executable.name, flush=True)


def check_store_info(info, mac, commerce_validation=False):
    require(info.get("ITSAppUsesNonExemptEncryption") is False, "Missing exact exempt-encryption declaration")
    if mac:
        require(info.get("LSApplicationCategoryType") == "public.app-category.productivity", "Mac Store category must match Productivity")
    require(info.get("ClipCloudKitEnvironment") == "Production", "Store candidate must declare Production CloudKit")
    require(info.get("ClipCloudKitProduction") == "YES" and info.get("ClipCloudKitDevelopment") == "NO",
            "Store candidate has mixed runtime environment flags")
    require(info.get("ClipUpdateChannel") == ("mac-app-store" if mac else "ios-app-store"),
            "Store candidate must use the platform App Store update channel")
    require(info.get("ClipUpdateFeedURL") == "https://clip.ioant.com/updates.json", "Store candidate must use only the official public Clip feed")
    if commerce_validation:
        require(info.get("ClipStoreProductID") == "com.ioant.clip.pro.lifetime", "Commerce validation requires the exact verified product ID")
    else:
        require(not info.get("ClipStoreProductID"), "Paid product activation requires separate reviewed release gate")


def check_store_signing(signed, profile, mac, bundle, identity, details, main):
    prefixes = ("Apple Distribution:", "3rd Party Mac Developer Application:") if mac else ("Apple Distribution:",)
    require(identity.startswith(prefixes) and details.get("Authority") == identity,
            "Store candidate must use the selected distribution application identity")
    permitted = profile.get("Entitlements", {})
    require(not profile.get("ProvisionedDevices") and not profile.get("ProvisionsAllDevices"),
            "Store candidate uses a device or enterprise provisioning profile")
    for key in ("get-task-allow", "com.apple.security.get-task-allow"):
        require(not signed.get(key) and not permitted.get(key), "Store candidate allows debugger attachment")
    app_id = signed.get("com.apple.application-identifier" if mac else "application-identifier")
    require(isinstance(app_id, str) and app_id.endswith("." + bundle),
            "Store candidate signed application identifier mismatch")
    if mac:
        require(signed.get("com.apple.security.app-sandbox") is True, "Mac Store candidate lacks App Sandbox")
    if main:
        require(permits_cloudkit(permitted.get("com.apple.developer.icloud-services")),
                "Store candidate profile does not authorize CloudKit service")
        require(claims_cloudkit(signed.get("com.apple.developer.icloud-services")),
                "Store candidate must claim concrete CloudKit services, not a wildcard")
        require(signed.get("com.apple.developer.icloud-container-environment") == "Production",
                "Store candidate signed CloudKit environment must be Production")
        env = permitted.get("com.apple.developer.icloud-container-environment")
        require(env == "Production" or (isinstance(env, list) and "Production" in env),
                "Store candidate profile does not authorize Production CloudKit")
        require(CONTAINER in permitted.get("com.apple.developer.icloud-container-identifiers", []),
                "Store candidate profile does not authorize Clip CloudKit container")
    else:
        for key in ("com.apple.developer.icloud-services", "com.apple.developer.icloud-container-identifiers",
                    "com.apple.developer.icloud-container-environment"):
            require(key not in signed, "Store capture extension must not carry CloudKit permissions")


def check(mode, app, team, version, build, identity, signing_plan=None, commerce_validation=False):
    require(mode in PLATFORMS, "Unsupported Clip ILS verification mode")
    store = mode in STORE_MODES
    require(not commerce_validation or store, "Commerce validation is Production-only")
    mac = mode in {"macos-test", "macos-appstore"}
    if store:
        require(bool(identity) and signing_plan is not None, "Store candidate requires an exact signing plan")
        require(signing_plan["team"]==team and signing_plan["identity"]==identity and signing_plan["platform"]==("macos" if mac else "ios"),"Store signing plan mismatch")
    simulator = mode == "ios-simulator"
    require(app.is_dir(), "App bundle is missing: " + str(app))
    base = app / "Contents" if mac else app
    info = plist(base / "Info.plist")
    bundle = "com.ioant.clip" if store else ("com.ioant.clip.macos" if mac else "com.ioant.clip.ios")
    require(info.get("CFBundleIdentifier") == bundle, "Clip bundle identifier mismatch")
    require(str(info.get("CFBundleShortVersionString")) == version, "Clip app version mismatch")
    require(str(info.get("CFBundleVersion")) == build, "Clip app build number mismatch")
    require(info.get("ClipCloudKitContainer") == CONTAINER, "Clip app CloudKit container mismatch")
    if store:
        check_store_info(info, mac, commerce_validation)
        manifest = (base/"Resources" if mac else base)/"PrivacyInfo.xcprivacy"
        require(manifest.is_file() and not manifest.is_symlink(),"Production required-reason privacy manifest missing")
        require(plist(manifest)==plist(ROOT/"Config/PrivacyInfo.xcprivacy"),"Production privacy manifest differs from reviewed source")
    else:
        require(info.get("ClipCloudKitEnvironment") == "Development", "Clip test package must use Development CloudKit")
    require(info.get("ClipCloudKitSmoke") == "NO" and info.get("ClipCloudKitUIReview") == "NO", "Release package includes a smoke/UI review build flag")
    if not store:
        require(info.get("ClipCloudKitDevelopment") == "YES", "Clip package is missing its Development feature flag")
    if not mac:
        platform = info.get("DTPlatformName")
        require(platform == ("iphonesimulator" if simulator else "iphoneos"), "Wrong iOS platform in package")
    exe = base / "MacOS" / info["CFBundleExecutable"] if mac else base / info["CFBundleExecutable"]
    require(exe.is_file(), "Clip executable missing")
    verify_arm64(exe)
    details = signature(app, team, identity, simulator=simulator)

    prefix = "com.ioant.clip.store." + ("macos" if mac else "ios") if store else bundle
    expected = {prefix + ".safari": "com.apple.Safari.web-extension"}
    expected[prefix + ".share"] = "com.apple.share-services"
    plug_ins = base / "PlugIns"
    found = {}
    for ext in plug_ins.glob("*.appex"):
        ebase = ext / "Contents" if mac else ext
        ext_info = plist(ebase / "Info.plist")
        ext_id = ext_info["CFBundleIdentifier"]
        require(ext_id in expected and ext_id not in found, "Unexpected or duplicate Clip extension")
        require(ext_info["NSExtension"]["NSExtensionPointIdentifier"] == expected[ext_id], "Wrong Clip extension point")
        require(str(ext_info.get("CFBundleShortVersionString")) == version, "Extension version mismatch")
        require(str(ext_info.get("CFBundleVersion")) == build, "Extension build mismatch")
        if mac:
            verify_arm64(ebase / "MacOS" / ext_info["CFBundleExecutable"])
        if store and not mac:
            verify_arm64(ebase / ext_info["CFBundleExecutable"])
        ext_details = signature(ext, team, identity if store else "", simulator=simulator)
        if not simulator:
            ext_profile = authorized_group(ext, mac, team)
            signed_ext = entitlements(ext)
            require(signed_ext.get("com.apple.security.application-groups") == [GROUP], "Extension App Group entitlement mismatch")
            require("com.apple.developer.icloud-services" not in signed_ext, "Capture extension must not access CloudKit")
            if store:
                check_store_signing(signed_ext, ext_profile, mac, ext_id, identity, ext_details, main=False)
                verify_store_identity(ext,ext_profile,signing_plan,ext_id)
        if ext_id.endswith(".safari"):
            res = ebase / "Resources" if mac else ebase
            require((res / "manifest.json").is_file(), "Safari extension manifest missing")
            require((res / "Popup" / "popup.html").is_file(), "Safari popup missing")
            require((res / "CaptureEngine" / "injected.js").is_file(), "Safari capture engine missing")
        if ext_id.endswith(".share"):
            attrs = ext_info["NSExtension"]["NSExtensionAttributes"]
            script = attrs["NSExtensionJavaScriptPreprocessingFile"] + ".js"
            require(((ebase/"Resources" if mac else ebase) / script).is_file(), "Share extension preprocessor missing")
        found[ext_id] = True
    require(set(found) == set(expected), "Missing Clip Safari/Share extensions")

    if simulator:
        subprocess.run([sys.executable, str(ROOT / "scripts/cloudkit/verify_simulator_smoke.py"),
                        str(app), bundle, "development"], check=True)
        subprocess.run([sys.executable, str(ROOT / "scripts/cloudkit/verify_capture_extensions.py"),
                        "simulator", str(app)], check=True)
    else:
        profile = authorized_group(app, mac, team)
        signed = entitlements(app)
        require(signed.get("com.apple.security.application-groups") == [GROUP], "Main Clip App Group entitlement mismatch")
        require(signed.get("com.apple.developer.icloud-container-identifiers") == [CONTAINER], "Signed CloudKit container mismatch")
        require("CloudKit" in signed.get("com.apple.developer.icloud-services", []), "Missing signed CloudKit service")
        signed_env = signed.get("com.apple.developer.icloud-container-environment")
        if store:
            check_store_signing(signed, profile, mac, bundle, identity, details, main=True)
            verify_store_identity(app,profile,signing_plan,bundle)
        else:
            require(signed_env == "Development", "Signed CloudKit environment differs from current Development-only app; distribution not ready")
        if mode == "ios-adhoc":
            require(bool(profile.get("ProvisionedDevices")), "Ad Hoc provisioning profile has no registered devices")
            for ext in plug_ins.glob("*.appex"):
                ext_profile = profile_of(ext, mac=False)
                require(bool(ext_profile.get("ProvisionedDevices")), "Ad Hoc extension provisioning profile has no registered devices")
        if mac and not store:
            subprocess.run([sys.executable, str(ROOT / "scripts/cloudkit/verify_signed_review.py"),
                            "macOS", str(app), team, CONTAINER], check=True)
        subprocess.run([sys.executable, str(ROOT / "scripts/cloudkit/verify_capture_extensions.py"),
                        "macOS" if mac else "iOS", str(app)], check=True)
    print("ILS_CLIP_APP_VERIFIED mode=" + mode + " bundle=" + bundle + " version=" + version + " build=" + build)


if __name__ == "__main__":
    commerce = sys.argv[-1] == "--commerce-validation"
    args = sys.argv[:-1] if commerce else sys.argv
    require(len(args) in (7,8) and (not commerce or len(args)==8), "usage: ils-verify-package.py MODE APP TEAM VERSION BUILD SIGNING_IDENTITY [STORE_SIGNING_PLAN] [--commerce-validation]")
    plan=json.loads(pathlib.Path(args[7]).read_text()) if len(args)==8 else None
    check(args[1], pathlib.Path(args[2]), *args[3:7], signing_plan=plan, commerce_validation=commerce)
