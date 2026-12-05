#!/usr/bin/env python3
"""Offline Clip ILS profile and packaging safety tests, with no Xcode installs."""
import ast
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / ".ils/project.json"
COMMON = ROOT / "scripts/ils-build-apple.sh"
VERIFIER = ROOT / "scripts/ils-verify-package.py"
WRAPPERS = {
    "macos-test": ROOT / "scripts/ils-build-macos.sh",
    "ios-simulator": ROOT / "scripts/ils-build-ios-simulator.sh",
    "ios-adhoc": ROOT / "scripts/ils-build-ios.sh",
    "macos-appstore-commerce": ROOT / "scripts/ils-build-store-candidate.sh",
    "ios-appstore-commerce": ROOT / "scripts/ils-build-store-candidate.sh",
}


class ClipILSIntegration(unittest.TestCase):
    def test_bash_and_python_syntax(self):
        for script in (COMMON, *WRAPPERS.values()):
            with self.subTest(script=script.name):
                r = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
                self.assertEqual(r.returncode, 0, r.stderr)
        ast.parse(VERIFIER.read_text(encoding="utf-8"))

    def test_manifest_compatible_with_ils(self):
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
        self.assertEqual(data["id"], "ioant-clip")
        self.assertEqual(data["branch"], "main")
        self.assertEqual(data["schema_version"], 1)
        profiles = {p["id"]: p for p in data["profiles"]}
        self.assertEqual(set(profiles), set(WRAPPERS))
        for name, profile in profiles.items():
            self.assertEqual(profile["lane"], name.removesuffix("-commerce"))
            if name.endswith("-commerce"):
                self.assertEqual(profile["environment"],"Production")
                self.assertEqual(profile["variant"],"commerce-validation")
                self.assertIn("--commerce-validation",profile["build_command"])
                self.assertIn("CLIP_PRIVATE_COMMERCE_VALIDATION=1",profile["build_command"])
                requirement=next(r for r in data["signing_requirements"] if r["profile_id"]==name)
                self.assertEqual(len(requirement["targets"]),3)
            self.assertEqual(profile["result_contract"], "ils-result-v1")
            self.assertEqual(profile["architecture"], "arm64")
            self.assertEqual(profile["build_type"], "native")
            self.assertIn(str(WRAPPERS[name].relative_to(ROOT)), profile["build_command"])
        self.assertTrue(profiles["ios-adhoc"]["requires_apple_team"])
        self.assertFalse(profiles["ios-simulator"].get("requires_apple_team", False))

    def test_extension_enabled_xcodegen_used(self):
        script = COMMON.read_text()
        self.assertIn("scripts/prepare_capture_extensions.py", script)
        self.assertIn('xcodegen generate --spec "$SPEC"', script)
        self.assertIn("com.ioant.clip.macos", script)
        self.assertIn("com.ioant.clip.ios", script)
        self.assertIn("Scripts_DO_NOT_EXIST", script) if False else None
        self.assertNotIn("xcodegen generate\n", script)

    def test_xcodegen_user_is_resolved_in_noninteractive_service_environment(self):
        source = COMMON.read_text()
        prefix = source.split("# ILS runs non-interactively:",1)[1].split("python3 scripts/prepare_capture_extensions.py",1)[0]
        result = subprocess.run(["bash","-c","set -eu\n# ILS runs non-interactively:"+prefix+'\n[[ "$USER" == "$(id -un)" && "$LOGNAME" == "$USER" ]]'],env={"PATH":"/usr/bin:/bin"},capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)

    def test_ils_temporary_spec_preserves_legacy_and_cleans_owned_file(self):
        source = COMMON.read_text()
        cleanup = source.split("on_exit() {", 1)[1].split("\ntrap on_exit EXIT", 1)[0]
        prepare = source.split("# Each ILS run owns", 1)[1].split('xcodegen generate --spec "$SPEC"', 1)[0]
        prepare = "# Each ILS run owns" + prepare
        for rc in (0, 7):
            with self.subTest(exit_code=rc), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                legacy = root / ".clip-extension-build.yml"
                legacy.write_text("developer-owned")
                generated = root / "GeneratedExtensions"
                generated.mkdir()
                (generated / "project.yml").write_text("generated-spec")
                script = (
                    'set -Eeuo pipefail\nROOT="$1"\nSTAGE=""\nDRAFT=""\nSPEC=""\nCURRENT_STAGE=preflight\n'
                    + "on_exit() {" + cleanup + "\ntrap on_exit EXIT\n"
                    + prepare
                    + '\n[[ "$SPEC" != "$ROOT/.clip-extension-build.yml" ]]\n'
                    + '[[ "$(cat "$SPEC")" == generated-spec ]]\n'
                    + f"exit {rc}\n"
                )
                result = subprocess.run(["bash", "-c", script, "test", tmp], capture_output=True, text=True)
                self.assertEqual(result.returncode, rc, result.stderr)
                self.assertEqual(legacy.read_text(), "developer-owned")
                self.assertEqual(list(root.glob(".clip-extension-build.*")), [legacy])

    def test_packaging_only_and_no_testflight(self):
        script = COMMON.read_text()
        self.assertNotIn("simctl install", script)
        self.assertNotIn("ios-deploy", script)
        self.assertNotIn("notarytool submit", script)
        self.assertNotIn("hdiutil attach", script)
        self.assertNotIn("hdiutil detach", script)
        self.assertNotIn("open -a", script)
        self.assertNotIn("osascript", script)
        self.assertIn("hdiutil create", script)
        self.assertIn("hdiutil verify", script)
        self.assertIn("release-testing", script)
        self.assertNotIn("app-store-connect", script)
        self.assertNotIn("--allowProvisioningDeviceRegistration", script)
        self.assertIn('"schema_version":1', script)
        self.assertIn("ILS_OUTPUT_DIR", script)

    def test_mac_automatic_signing_and_adhoc_cloud_environment(self):
        import plistlib
        source = COMMON.read_text()
        mac = source.split("\nmacos-test)", 1)[1].split("\nios-simulator)", 1)[0]
        self.assertIn("CODE_SIGN_STYLE=Automatic", mac)
        self.assertIn('"CODE_SIGN_IDENTITY=Apple Development"', mac)
        self.assertNotIn('"CODE_SIGN_IDENTITY=$IDENTITY"', mac)
        self.assertIn('verify macos-test "$APP" "$TEAM" "$VERSION" "$BUILD" "$IDENTITY"', mac)
        self.assertIn('/usr/bin/codesign --force --sign "$IDENTITY" "$DRAFT"', mac)
        export = source.split('cat > "$OPTIONS" <<EOF\n', 1)[1].split('\nEOF', 1)[0]
        options = plistlib.loads(export.encode())
        self.assertEqual(options["method"], "release-testing")
        self.assertEqual(options["iCloudContainerEnvironment"], "Development")
        self.assertEqual(options["signingStyle"], "automatic")
        self.assertIn('signed_env == "Development"', VERIFIER.read_text())

    def test_mac_architecture_is_explicit_and_checked_in_embedded_extension(self):
        source = COMMON.read_text()
        mac = source.split("\nmacos-test)", 1)[1].split("\nios-simulator)", 1)[0]
        self.assertIn("ARCHS=arm64 ONLY_ACTIVE_ARCH=NO", mac)
        self.assertIn('"${ILS_ARCHITECTURE:-arm64}" == arm64', mac)
        verifier = VERIFIER.read_text()
        self.assertIn("verify_arm64(exe)", verifier)
        self.assertIn('verify_arm64(ebase / "MacOS" / ext_info["CFBundleExecutable"])', verifier)
        import importlib.util
        from unittest.mock import patch
        spec = importlib.util.spec_from_file_location("clip_ils_verifier", VERIFIER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory(prefix="clip-arch-check-") as tmp:
            executable = Path(tmp) / "Clip"
            executable.touch()
            with patch.object(module, "run", return_value=(b"arm64\n", b"")):
                module.verify_arm64(executable)
            for slices in (b"x86_64 arm64\n", b"x86_64\n"):
                with patch.object(module, "run", return_value=(slices, b"")):
                    with self.assertRaisesRegex(RuntimeError, "actual architectures:"):
                        module.verify_arm64(executable)

    def test_fails_closed_on_missing_real_signing(self):
        common = COMMON.read_text()
        validator = VERIFIER.read_text()
        self.assertIn("ILS_APPLE_SIGNING_IDENTITY", common)
        self.assertIn("ILS_APPLE_TEAM_ID", common)
        self.assertIn("Apple\\ Development:", common)
        self.assertIn("CloudKit environment differs from current Development-only app", validator)
        self.assertIn("Provisioning profile does not authorize Clip App Group", validator)
        self.assertIn("ProvisionedDevices", validator)
        self.assertIn("Safari", validator)
        self.assertIn("Share", validator)
        self.assertIn("TeamIdentifier", validator)

    def test_chromium_zip_and_bridge_are_portable_and_non_mutating(self):
        import importlib.util
        source=ROOT / "scripts/ils-package-chromium.py"
        ast.parse(source.read_text())
        spec=importlib.util.spec_from_file_location("clip_chromium_package",source)
        module=importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory(prefix="clip-ils-chromium-") as temp:
            root=Path(temp)
            zip_path,ext_id=module.build(root)
            self.assertTrue(zip_path.is_file())
            self.assertEqual(len(ext_id),32)
            with zipfile.ZipFile(zip_path) as archive:
                files=set(archive.namelist())
                manifest=json.loads(archive.read("manifest.json"))
                self.assertEqual(manifest["manifest_version"],3)
                self.assertIn("nativeMessaging",manifest["permissions"])
                self.assertIn(manifest["action"]["default_popup"],files)
                self.assertIn("CaptureEngine/injected.js",files)
                self.assertIn("Icons/icon-128.png",files)
                self.assertIn(manifest["background"]["service_worker"],files)
                self.assertIn("alarms",manifest["permissions"])
                self.assertIn("_locales/zh_CN/messages.json",files)
                self.assertFalse(any(name.startswith("/") or ".." in Path(name).parts for name in files))
                self.assertFalse(any(name.endswith(".pem") or name.endswith(".crx") for name in files))
            unpacked=root / "Chrome/ioant-Clip-Chromium-Extension"
            with zipfile.ZipFile(zip_path) as archive:
                self.assertEqual({str(f.relative_to(unpacked)) for f in unpacked.rglob("*") if f.is_file()},set(archive.namelist()))
                for name in archive.namelist():
                    self.assertEqual((unpacked/name).read_bytes(),archive.read(name))
            command=root / "Chrome/Install Browser Bridge.command"
            self.assertEqual(command.stat().st_mode & 0o777,0o755)
            subprocess.run(["bash","-n",str(command)],check=True)
            self.assertIn('/usr/bin/python3 "Bridge/scripts/install_native_host.py"',command.read_text())
            self.assertIn("--browser both",command.read_text())
            bridge=root / "Chrome/Bridge"
            self.assertTrue((bridge/"scripts/install_native_host.py").is_file())
            self.assertTrue((bridge/"NativeMessaging/host.py").is_file())
            self.assertTrue((bridge/"BrowserExtension/manifest.json").is_file())
            self.assertTrue((root/"Chrome/README.txt").is_file())
            self.assertIn("chrome://extensions",(root/"Chrome/README.txt").read_text())
            # Build only: no host installation or browser state changes.
            self.assertNotIn("installer.install(",source.read_text())
            self.assertNotIn("subprocess.run([\"open\"",source.read_text())

    def test_packaged_bridge_installer_uses_preserved_chromium_id(self):
        import importlib.util
        import plistlib
        package_source=ROOT / "scripts/ils-package-chromium.py"
        spec=importlib.util.spec_from_file_location("clip_chromium_package",package_source)
        package=importlib.util.module_from_spec(spec)
        spec.loader.exec_module(package)
        with tempfile.TemporaryDirectory(prefix="clip-ils-bridge-") as tmp:
            root=Path(tmp)
            _,extension_id=package.build(root)
            installer_path=root / "Chrome/Bridge/scripts/install_native_host.py"
            spec=importlib.util.spec_from_file_location("clip_installer_from_dmg",installer_path)
            installer=importlib.util.module_from_spec(spec)
            spec.loader.exec_module(installer)
            app=root / "ioant-Clip-macOS.app"
            contents=app/"Contents"
            contents.mkdir(parents=True)
            (contents/"Info.plist").write_bytes(
                plistlib.dumps({"CFBundleIdentifier":"com.ioant.clip.macos"}))
            support=root/"LocalApplicationSupport"
            registered_id=installer.install(app,support,("Google/Chrome","Microsoft Edge"))
            self.assertEqual(registered_id,extension_id)
            expected=["chrome-extension://"+extension_id+"/"]
            for browser in ("Google/Chrome","Microsoft Edge"):
                host=support/browser/"NativeMessagingHosts/com.ioant.clip.capture.json"
                data=json.loads(host.read_text())
                self.assertEqual(data["allowed_origins"],expected)
                self.assertEqual(data["name"],"com.ioant.clip.capture")
                self.assertTrue(Path(data["path"]).is_file())
                legacy=support/browser/"NativeMessagingHosts/com.ioant.note.capture.json"
                self.assertEqual(json.loads(legacy.read_text())["allowed_origins"],expected)
            config=support/"ioant-Clip/NativeMessaging/config.json"
            self.assertEqual(json.loads(config.read_text())["allowed_origins"],expected)

    def test_macos_ils_includes_chromium_companion_not_ios(self):
        source=COMMON.read_text()
        self.assertIn('python3 scripts/ils-package-chromium.py --destination "$STAGE"',source)
        self.assertIn('CHROMIUM_ZIP="$STAGE/Chrome/ioant-Clip-Chromium-Extension.zip"',source)
        self.assertIn('CHROMIUM_COMPANION="$OUT/ioant-Clip-$VERSION-$BUILD-Chromium-Extension.zip"',source)
        self.assertIn('hdiutil create -volname ioant-Clip -srcfolder "$STAGE"',source)
        self.assertNotIn("chrome://extensions",source)

    def test_entrypoints_reject_unsupported_modes_before_xcode(self):
        cases = [
            (WRAPPERS["macos-test"], ["--release"]),
            (WRAPPERS["ios-adhoc"], ["--testflight"]),
            (WRAPPERS["ios-simulator"], ["--adhoc"]),
        ]
        for script, args in cases:
            r = subprocess.run(["bash", str(script), *args], capture_output=True, text=True, timeout=4)
            self.assertEqual(r.returncode, 2, (script, r.stdout, r.stderr))


if __name__ == "__main__":
    unittest.main()
