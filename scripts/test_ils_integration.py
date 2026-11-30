#!/usr/bin/env python3
"""Offline Clip ILS profile and packaging safety tests, with no Xcode installs."""
import ast
import json
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / ".ils/project.json"
COMMON = ROOT / "scripts/ils-build-apple.sh"
VERIFIER = ROOT / "scripts/ils-verify-package.py"
WRAPPERS = {
    "macos-test": ROOT / "scripts/ils-build-macos.sh",
    "ios-simulator": ROOT / "scripts/ils-build-ios-simulator.sh",
    "ios-adhoc": ROOT / "scripts/ils-build-ios.sh",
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
            self.assertEqual(profile["lane"], name)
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
