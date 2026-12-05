"""Generate separate extension build spec and Safari resources. No portal or user-data access."""
import argparse, json, pathlib, re, shutil
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--environment', choices=('Development', 'Production'), default='Development')
parser.add_argument('--store-candidate', action='store_true', help='Private export candidate without live StoreKit product activation')
args = parser.parse_args()
production = args.environment == 'Production'
if args.store_candidate and not production:
    parser.error('--store-candidate requires Production')
root = pathlib.Path(__file__).resolve().parents[1]
# One source of marketing version and default build number for base and generated specs.
project_text = (root / "project.yml").read_text()
def version_setting(name, pattern):
    matches = re.findall(r"^\s*" + name + r":\s*['\"]?(" + pattern + r")['\"]?\s*$", project_text, re.M)
    assert len(matches) == 1, "Expected one " + name
    return matches[0]
marketing_version = version_setting("MARKETING_VERSION", r"[0-9]+\.[0-9]+\.[0-9]+")
default_build = version_setting("CURRENT_PROJECT_VERSION", r"[1-9][0-9]*")
generated = root / "GeneratedExtensions"
generated.mkdir(exist_ok=True)
source = root / "BrowserExtension"
# XcodeGen cannot safely reference the nested App/Resources group both as
# part of the app source tree and as an independent extension source.
# Stage the canonical artwork outside App; both Share targets reuse these bytes.
brand = generated / "ShareBrandAssets" / "Brand.xcassets"
shutil.copytree(root / "App/Resources/Brand.xcassets", brand, dirs_exist_ok=True)
brand_resource = {"path": str(brand.relative_to(root)), "buildPhase": "resources"}
core = ["Sources/ClipCore/Capture/SharedCaptureInbox.swift", "Sources/ClipCore/Capture/SharedExtensionEvidence.swift", "Sources/ClipCore/Capture/ShareCaptureComposer.swift", "Sources/ClipCore/Capture/SafariCaptureBridge.swift", "Sources/ClipCore/Capture/CaptureLanguage.swift", "Sources/ClipCore/Capture/WebCapture.swift", "Sources/ClipCore/Notes/NotePart.swift", "Sources/ClipCore/Notes/MediaFileReference.swift", "Sources/ClipCore/Notes/ClipAssetReference.swift"]
targets = {}
def extension_sources(name, original, localized=False):
    dest = generated / name
    dest.mkdir(exist_ok=True)
    for path in [original, *core]:
        source = root / path
        shutil.copyfile(source, dest / source.name)
    if localized:
        shutil.copyfile(root / 'App/Localization/Localizable.xcstrings', dest / 'Localizable.xcstrings')
    return [str(dest.relative_to(root))]

for platform, suffix in (("macOS","macos"), ("iOS","ios")):
    main_id = "com.ioant.clip" if production else "com.ioant.clip."+suffix
    extension_prefix = "com.ioant.clip.store."+suffix if production else main_id
    target = "ioant-Clip-" + platform
    safari = target + "-Safari"
    dest = generated / (platform + "Safari")
    shutil.copytree(source, dest, dirs_exist_ok=True)
    popup = dest/"Popup/popup.html"
    popup_html = popup.read_text().replace('data-transport="chromium"', 'data-transport="safari"')
    if platform == "iOS":
        popup_html = popup_html.replace('data-platform="desktop"', 'data-platform="ios"')
    popup.write_text(popup_html)
    manifest = json.loads((dest/"manifest.json").read_text())
    manifest.pop("key",None)
    manifest.pop("background",None)
    manifest["permissions"] = [p for p in manifest["permissions"] if p not in ("alarms","storage")]
    if (dest/"Background").is_dir(): shutil.rmtree(dest/"Background")
    (dest/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
    for name in ("popup.js","localization.js","popup-entry.js"):
        path = dest/"Popup"/name
        js = path.read_text().replace("chrome.", "(globalThis.browser ?? globalThis.chrome).")
        js = js.replace("com.ioant.clip.capture",main_id)
        path.write_text(js)
    resources = [{"path":str((dest/name).relative_to(root)), "type":"folder", "buildPhase":"resources"} for name in ("CaptureEngine","Popup","_locales","Icons")]
    resources.append({"path":str((dest/"manifest.json").relative_to(root)), "buildPhase":"resources"})
    targets[safari] = {"type":"app-extension","platform":platform,
        "sources":extension_sources(platform+"SafariSources","Extensions/Safari/SafariWebExtensionHandler.swift")+resources,
        "settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":extension_prefix+".safari","INFOPLIST_FILE":"Config/SafariExtension-Info.plist","APPLICATION_EXTENSION_API_ONLY":"YES","CODE_SIGN_ENTITLEMENTS":"Config/"+("MacSafariExtension" if platform=="macOS" else "CaptureExtension")+".entitlements","SKIP_INSTALL":"YES"}}}
    deps = [{"target":safari,"embed":True}]
    if platform == "iOS":
        share = target + "-Share"
        share_resources = generated / "iOSShareResources"
        share_resources.mkdir(exist_ok=True)
        preprocessor = share_resources / "ClipPageCapture.js"
        preprocessor.write_text(
            (source / "CaptureEngine/injected.js").read_text()
            + "\n" + (root / "Extensions/Share/PageCaptureBridge.js").read_text()
        )
        share_sources = extension_sources("iOSShareSources","Extensions/Share/ShareViewController.swift",localized=True)
        shutil.copyfile(root / "Extensions/Share/ShareURLPageLoader.swift", generated / "iOSShareSources/ShareURLPageLoader.swift")
        share_sources.append({"path":str(preprocessor.relative_to(root)), "buildPhase":"resources"})
        # Reuse the exact app brand asset, not a separately rendered icon.
        share_sources.append(brand_resource.copy())
        targets[share] = {"type":"app-extension","platform":"iOS","sources":share_sources,"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":extension_prefix+".share","INFOPLIST_FILE":"Config/ShareExtension-Info.plist","CODE_SIGN_ENTITLEMENTS":"Config/CaptureExtension.entitlements","APPLICATION_EXTENSION_API_ONLY":"YES","SKIP_INSTALL":"YES","TARGETED_DEVICE_FAMILY":"1,2"}}}
        deps.append({"target":share,"embed":True})
    else:
        share = target + "-Share"
        share_resources = generated / "macOSShareResources"
        share_resources.mkdir(exist_ok=True)
        preprocessor = share_resources / "ClipPageCapture.js"
        preprocessor.write_text((source / "CaptureEngine/injected.js").read_text() + "\n" + (root / "Extensions/Share/PageCaptureBridge.js").read_text())
        share_sources = extension_sources("macOSShareSources","Extensions/Share/MacShareViewController.swift",localized=True)
        share_sources += [{"path":str(preprocessor.relative_to(root)),"buildPhase":"resources"},brand_resource.copy()]
        targets[share] = {"type":"app-extension","platform":"macOS","sources":share_sources,"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":extension_prefix+".share","INFOPLIST_FILE":"Config/MacShareExtension-Info.plist","CODE_SIGN_ENTITLEMENTS":"Config/MacSafariExtension.entitlements","APPLICATION_EXTENSION_API_ONLY":"YES","SKIP_INSTALL":"YES","ENABLE_HARDENED_RUNTIME":"YES"}}}
        deps.append({"target":share,"embed":True})
    if production:
        for dep in deps:
            targets[dep["target"]]["settings"]["base"]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited) CLIP_CLOUDKIT_PRODUCTION"
    settings = {"PRODUCT_BUNDLE_IDENTIFIER":main_id,"INFOPLIST_FILE":"Config/CloudKitReview-Info.plist","CODE_SIGN_ENTITLEMENTS":"Config/CloudKitExtensions.entitlements","CLIP_CLOUDKIT_CONTAINER":"iCloud.com.ioant.clip","CLIP_CLOUDKIT_SMOKE":"NO","CLIP_CLOUDKIT_UI_REVIEW":"NO","CLIP_CLOUDKIT_DEVELOPMENT":"YES","SWIFT_ACTIVE_COMPILATION_CONDITIONS":"$(inherited) CLIP_CLOUDKIT_REVIEW CLIP_CLOUDKIT_DEVELOPMENT CLIP_CAPTURE_EXTENSIONS"}
    if production:
        settings.update({
            "INFOPLIST_FILE": "Config/CloudKitStoreCandidate-Info.plist" if args.store_candidate else "Config/CloudKitProduction-Info.plist",
            "CODE_SIGN_ENTITLEMENTS": "Config/CloudKitProduction-" + platform + ".entitlements",
            "CLIP_CLOUDKIT_DEVELOPMENT": "NO",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) CLIP_CLOUDKIT_REVIEW CLIP_CLOUDKIT_PRODUCTION CLIP_CAPTURE_EXTENSIONS",
            "CLIP_UPDATE_CHANNEL": "mac-app-store" if platform == "macOS" else "ios-app-store",
            "CLIP_UPDATE_FEED_URL": "https://clip.ioant.com/updates.json",
        })
    if platform=="macOS":
        settings["ENABLE_HARDENED_RUNTIME"]="YES"
        settings["INFOPLIST_KEY_LSApplicationCategoryType"]="public.app-category.productivity"
    else: settings.update({"TARGETED_DEVICE_FAMILY":"1,2","INFOPLIST_KEY_UILaunchScreen_Generation":"YES","INFOPLIST_KEY_UIApplicationSceneManifest_Generation":"YES"})
    settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
    sources = ["App", "Sources/ClipCore", f"Resources/AppIcons/{platform}.xcassets", {"path":"Website/guide","type":"folder","buildPhase":"resources"}]
    if production:
        sources.append({"path":"Config/PrivacyInfo.xcprivacy","buildPhase":"resources"})
    targets[target]={"type":"application","platform":platform,"sources":sources,"dependencies":deps,"settings":{"base":settings}}
spec={"name":"ioant-Clip","options":{"bundleIdPrefix":"com.ioant","deploymentTarget":{"macOS":"14.0","iOS":"17.0"}},"settings":{"base":{"SWIFT_VERSION":"5.0","GENERATE_INFOPLIST_FILE":"YES","MARKETING_VERSION":marketing_version,"CURRENT_PROJECT_VERSION":default_build,"INFOPLIST_KEY_CFBundleDisplayName":"ioant-Clip","CODE_SIGN_STYLE":"Automatic","CLIP_UPDATE_CHANNEL":"","CLIP_UPDATE_FEED_URL":"","REGISTER_APP_GROUPS":"YES","DEVELOPMENT_TEAM":"64RS366WKG"}},"targets":targets}
# JSON is valid YAML; place spec at root so paths are relative to the project.
(root/"GeneratedExtensions"/"project.yml").write_text(json.dumps(spec,indent=2)+"\n")
