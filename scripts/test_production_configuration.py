#!/usr/bin/env python3
"""Check generated build environments without touching the real generated project."""
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

class ProductionConfigurationTests(unittest.TestCase):
    def test_generation_is_explicit_and_preserves_development_defaults(self):
        with tempfile.TemporaryDirectory(prefix="clip-build-environment-") as directory:
            root = Path(directory)
            for name in ("BrowserExtension", "Extensions", "Sources/ClipCore", "Config", "App/Resources/Brand.xcassets"):
                shutil.copytree(ROOT / name, root / name)
            for name in ("scripts/prepare_capture_extensions.py", "App/Localization/Localizable.xcstrings", "project.yml"):
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / name, target)
            def generate(*args):
                subprocess.run([sys.executable, str(root/"scripts/prepare_capture_extensions.py"), *args], check=True)
                return json.loads((root/"GeneratedExtensions/project.yml").read_text())
            default = generate()
            self.assertEqual(default, generate("--environment", "Development"))
            prod = generate("--environment", "Production")
            candidate = generate("--environment", "Production", "--store-candidate")
            for platform in ("macOS", "iOS"):
                target = "ioant-Clip-" + platform
                dev = default["targets"][target]["settings"]["base"]
                release = prod["targets"][target]["settings"]["base"]
                private = candidate["targets"][target]["settings"]["base"]
                self.assertEqual({k:v for k,v in private.items() if k!="INFOPLIST_FILE"}, {k:v for k,v in release.items() if k!="INFOPLIST_FILE"})
                candidate_info=plistlib.loads((root/private["INFOPLIST_FILE"]).read_bytes())
                paid_info=plistlib.loads((root/release["INFOPLIST_FILE"]).read_bytes())
                self.assertIs(candidate_info.get("ITSAppUsesNonExemptEncryption"),False)
                self.assertIs(paid_info.get("ITSAppUsesNonExemptEncryption"),False)
                for settings in (dev,release,private):
                    if platform=="macOS":
                        self.assertEqual(settings.get("INFOPLIST_KEY_LSApplicationCategoryType"),"public.app-category.productivity")
                    else:
                        self.assertNotIn("INFOPLIST_KEY_LSApplicationCategoryType",settings)
                self.assertNotIn("ClipStoreProductID",candidate_info)
                self.assertEqual(paid_info["ClipStoreProductID"],"com.ioant.clip.pro.lifetime")
                self.assertEqual(candidate_info,{k:v for k,v in paid_info.items() if k!="ClipStoreProductID"})
                self.assertEqual(dev["PRODUCT_BUNDLE_IDENTIFIER"], "com.ioant.clip."+platform.lower())
                self.assertEqual(release["PRODUCT_BUNDLE_IDENTIFIER"], "com.ioant.clip")
                self.assertEqual(dev["CLIP_CLOUDKIT_DEVELOPMENT"], "YES")
                self.assertIn("CLIP_CLOUDKIT_DEVELOPMENT", dev["SWIFT_ACTIVE_COMPILATION_CONDITIONS"])
                self.assertEqual(release["CLIP_CLOUDKIT_DEVELOPMENT"], "NO")
                self.assertIn("CLIP_CLOUDKIT_PRODUCTION", release["SWIFT_ACTIVE_COMPILATION_CONDITIONS"])
                self.assertNotIn("CLIP_CLOUDKIT_DEVELOPMENT", release["SWIFT_ACTIVE_COMPILATION_CONDITIONS"])
                self.assertEqual(release["CLIP_UPDATE_CHANNEL"], "mac-app-store" if platform=="macOS" else "ios-app-store")
                for settings, environment in ((dev,"Development"),(release,"Production")):
                    ent = plistlib.loads((root/settings["CODE_SIGN_ENTITLEMENTS"]).read_bytes())
                    info = plistlib.loads((root/settings["INFOPLIST_FILE"]).read_bytes())
                    self.assertEqual(ent["com.apple.developer.icloud-container-environment"], environment)
                    self.assertEqual(info["ClipCloudKitEnvironment"], environment)
                    self.assertEqual(ent["com.apple.developer.icloud-container-identifiers"], ["iCloud.com.ioant.clip"])
                    self.assertEqual(ent["com.apple.security.application-groups"], ["group.com.ioant.clip"])
                    self.assertEqual(bool(ent.get("com.apple.security.app-sandbox")), environment=="Production" and platform=="macOS")
                privacy_resource={"path":"Config/PrivacyInfo.xcprivacy","buildPhase":"resources"}
                self.assertIn(privacy_resource,prod["targets"][target]["sources"])
                self.assertIn(privacy_resource,candidate["targets"][target]["sources"])
                self.assertNotIn(privacy_resource,default["targets"][target]["sources"])
                privacy=plistlib.loads((root/"Config/PrivacyInfo.xcprivacy").read_bytes())
                self.assertEqual({item["NSPrivacyAccessedAPIType"]:item["NSPrivacyAccessedAPITypeReasons"] for item in privacy["NSPrivacyAccessedAPITypes"]},{"NSPrivacyAccessedAPICategoryUserDefaults":["CA92.1"],"NSPrivacyAccessedAPICategoryFileTimestamp":["C617.1"]})
                self.assertEqual(default["targets"][target]["dependencies"], prod["targets"][target]["dependencies"])
                for dep in prod["targets"][target]["dependencies"]:
                    ext = prod["targets"][dep["target"]]["settings"]["base"]
                    old = default["targets"][dep["target"]]["settings"]["base"]
                    self.assertEqual(ext["PRODUCT_BUNDLE_IDENTIFIER"], old["PRODUCT_BUNDLE_IDENTIFIER"].replace("com.ioant.clip.", "com.ioant.clip.store.", 1))
                    self.assertEqual(ext["SWIFT_ACTIVE_COMPILATION_CONDITIONS"], "$(inherited) CLIP_CLOUDKIT_PRODUCTION")
                    self.assertEqual({k:v for k,v in ext.items() if k not in ("PRODUCT_BUNDLE_IDENTIFIER","SWIFT_ACTIVE_COMPILATION_CONDITIONS")}, {k:v for k,v in old.items() if k!="PRODUCT_BUNDLE_IDENTIFIER"})
                    ent = plistlib.loads((root/ext["CODE_SIGN_ENTITLEMENTS"]).read_bytes())
                    self.assertNotIn("com.apple.developer.icloud-services", ent)
            self.assertEqual(default, generate(), "Production generation must not persist into default builds")

    def test_capture_routing_names_are_separate(self):
        for name,expected in (("SharedCaptureInbox.swift",("CaptureInbox-Production","CaptureInbox")),("SharedExtensionEvidence.swift",("production-extension-","extension-")),("CaptureLanguage.swift",("production-interface-language.json","interface-language.json"))):
            source=(ROOT/"Sources/ClipCore/Capture"/name).read_text()
            self.assertIn("#if CLIP_CLOUDKIT_PRODUCTION",source)
            for value in expected: self.assertIn(value,source)

    def test_production_purchase_override_is_compiled_out(self):
        store=(ROOT/"App/Features/Library/LocalLibraryStore.swift").read_text()
        apply=store.split("private func applyEffectivePurchaseAccess()",1)[1].split("#endif",1)[0]
        self.assertIn("#if CLIP_CLOUDKIT_PRODUCTION",apply)
        release,development=apply.split("#else",1)
        self.assertNotIn("localProTestEnabled",release)
        self.assertIn("localProTestEnabled ? .pro",development)
        refresh=store.split("private func refresh(_ db:",1)[1].split("#endif",1)[0]
        release,development=refresh.split("#else",1)
        self.assertIn("let testEnabled = false",release)
        self.assertNotIn("hasLocalProTestClip()",release)
        self.assertIn("hasLocalProTestClip()",development)
        repository=(ROOT/"Sources/ClipCore/Persistence/V2/ClipLocalRepository.swift").read_text()
        production,development=repository.split("public func hasLocalProTestClip()",1)[1].split("#endif",1)[0].split("#else",1)
        self.assertIn("#if CLIP_CLOUDKIT_PRODUCTION",production)
        self.assertIn("return false",production)
        self.assertNotIn("freecat",production)
        self.assertIn("freecat",development)

    def test_only_private_production_ils_profiles_are_declared(self):
        profiles = json.loads((ROOT/".ils/project.json").read_text())["profiles"]
        development = [p for p in profiles if p.get("environment") != "Production"]
        self.assertEqual({p["lane"] for p in development}, {"macos-test","ios-simulator","ios-adhoc"})
        production = [p for p in profiles if p.get("environment") == "Production"]
        self.assertEqual({p["lane"] for p in production}, {"macos-appstore","ios-appstore"})
        self.assertEqual(len(production),2)
        for p in production:
            self.assertEqual(p["variant"],"commerce-validation")
            self.assertEqual(p["result_contract"],"ils-result-v1")
            self.assertEqual(p["build_command"],"CLIP_PRIVATE_COMMERCE_VALIDATION=1 bash scripts/ils-build-store-candidate.sh "+p["lane"]+" --commerce-validation")
            self.assertNotIn("package_command",p)
            self.assertFalse(p.get("testflight_create_group",False))
            self.assertFalse(p.get("testflight_submit_beta_review",False))
        self.assertIn("if let inbox = SharedCaptureInbox.directory",
                      (ROOT/"App/Features/Library/LocalLibraryStore.swift").read_text())

if __name__ == "__main__":
    unittest.main()
