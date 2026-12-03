"""Inspect unsigned Release-mode package structure only, never deploy.

Development CloudKit builds are deliberately NOT distribution candidates.
Missing production gates are reported explicitly, not passed by compilation.
"""
import json, pathlib, plistlib, sys

def inspect(platform, app):
    mac = platform == "macOS"
    base = app/"Contents" if mac else app
    info = plistlib.loads((base/"Info.plist").read_bytes())
    bundle = "com.ioant.clip."+("macos" if mac else "ios")
    assert info["CFBundleIdentifier"] == bundle
    assert info["CFBundleShortVersionString"] and info["CFBundleVersion"]
    assert info.get("ClipCloudKitContainer")=="iCloud.com.ioant.clip"
    assert info.get("ClipCloudKitEnvironment")=="Development"
    assert info.get("ClipCloudKitSmoke")=="NO"
    assert info.get("ClipCloudKitUIReview")=="NO"
    expected = {bundle+".safari":"com.apple.Safari.web-extension"}
    expected[bundle+".share"]="com.apple.share-services"
    seen = set()
    for ext in (base/"PlugIns").glob("*.appex"):
        extbase = ext/"Contents" if mac else ext
        data = plistlib.loads((extbase/"Info.plist").read_bytes())
        identifier=data["CFBundleIdentifier"]
        assert identifier in expected and identifier not in seen
        assert data["NSExtension"]["NSExtensionPointIdentifier"]==expected[identifier]
        assert data["CFBundleShortVersionString"]==info["CFBundleShortVersionString"]
        assert data["CFBundleVersion"]==info["CFBundleVersion"]
        if identifier.endswith(".safari"):
            resources=extbase/"Resources" if mac else extbase
            manifest=json.loads((resources/"manifest.json").read_text())
            assert "key" not in manifest
            from test_extension_icons import check_icons
            check_icons(resources)
            assert (resources/"Popup/popup.html").is_file()
            assert (resources/"CaptureEngine/injected.js").is_file()
        else:
            attrs=data["NSExtension"]["NSExtensionAttributes"]
            assert ((extbase/"Resources" if mac else extbase)/(attrs["NSExtensionJavaScriptPreprocessingFile"]+".js")).is_file()
        print("PASS: embedded extension",identifier,flush=True)
        seen.add(identifier)
    assert seen==set(expected), "extension set incomplete"
    manifests=list(app.rglob("PrivacyInfo.xcprivacy"))
    for item in manifests:
        plistlib.loads(item.read_bytes())
    print("Package privacy manifests:",len(manifests),flush=True)
    print("PASS: unsigned Release-mode",platform,"package identity",info["CFBundleShortVersionString"],info["CFBundleVersion"],flush=True)
    print("NOT DISTRIBUTION READY: Development CloudKit; unsigned; production entitlements, privacy review, device acceptance and store metadata pending",flush=True)

if __name__=="__main__":
    assert len(sys.argv)==3 and sys.argv[1] in ("macOS","iOS")
    inspect(sys.argv[1],pathlib.Path(sys.argv[2]))
