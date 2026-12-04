#!/usr/bin/env python3
import importlib.util
import io
import json
import pathlib
import plistlib
import struct
import tempfile
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[1]
def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module
host = load("host", ROOT / "NativeMessaging/host.py")
installer = load("installer", ROOT / "scripts/install_native_host.py")

class NativeHostTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.inbox = self.root / "inbox"
        self.origin = "chrome-extension://" + installer.extension_id() + "/"
        self.config = {"allowed_origins": [self.origin], "app_path": "/not/executed"}
        self.contact = self.root / "last-contact.json"
        self.capture = {"version":1,"title":"测试","sourceURL":"https://example.com","mode":"page","html":"<b>样式</b>","text":"样式"}
    def run_message(self, value=None, origin=None, frame=None, launch=lambda path: True):
        if frame is None:
            body = json.dumps(value).encode()
            frame = struct.pack("=I", len(body)) + body
        result = io.BytesIO()
        host.serve(io.BytesIO(frame), result, origin or self.origin, self.config, self.inbox, launch, self.contact)
        data = result.getvalue()
        self.assertEqual(struct.unpack("=I", data[:4])[0], len(data)-4)
        return json.loads(data[4:])
    def test_framed_capture(self):
        result = self.run_message({"version":1,"action":"capture","capture":self.capture})
        self.assertTrue(result["ok"]); self.assertTrue(result["opened"])
        path = self.inbox / (result["id"] + ".json")
        self.assertEqual(json.loads(path.read_text()), self.capture)
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
    def test_ping_is_authorized_and_does_not_capture_or_launch(self):
        def fail_launch(path):
            self.fail("ping launched application")
        message = {"version":1,"action":"ping"}
        self.assertFalse(self.run_message(message, origin="chrome-extension://unknown/")["ok"])
        self.assertFalse(self.contact.exists())
        result = self.run_message(message, launch=fail_launch)
        self.assertEqual(result, {"ok": True, "state": "reachable", "version": 1, "appState": "invalid"})
        self.assertFalse(self.inbox.exists())
        self.assertEqual(set(json.loads(self.contact.read_text())), {"version", "unixSeconds"})
        (self.root / "interface-language.json").write_text(json.dumps({"version":1,"language":"zh-Hans"}))
        self.assertEqual(self.run_message(message, launch=fail_launch)["language"], "zh-Hans")
        (self.root / "interface-language.json").write_text(json.dumps({"version":1,"language":"../../bad"}))
        self.assertNotIn("language", self.run_message(message, launch=fail_launch))
        self.assertEqual(self.contact.stat().st_mode & 0o777, 0o600)
    def test_ping_valid_missing_and_wrong_app(self):
        app = self.root / "Clip.app"
        self.config["app_path"] = str(app)
        ping = {"version":1,"action":"ping"}
        self.assertEqual(self.run_message(ping)["appState"], "missing")
        (app/"Contents/MacOS").mkdir(parents=True)
        info = app/"Contents/Info.plist"
        info.write_bytes(plistlib.dumps({"CFBundleIdentifier":"com.ioant.clip.macos","CFBundleExecutable":"Clip"}))
        self.assertEqual(self.run_message(ping)["appState"], "invalid")
        exe = app/"Contents/MacOS/Clip"
        exe.write_text("fixture"); exe.chmod(0o700)
        self.assertEqual(self.run_message(ping)["appState"], "available")
        info.write_bytes(plistlib.dumps({"CFBundleIdentifier":"com.example.other","CFBundleExecutable":"Clip"}))
        self.assertEqual(self.run_message(ping)["appState"], "invalid")
        self.assertFalse(self.inbox.exists())
    def test_ping_language_changes_and_bad_file_do_not_launch(self):
        ping = {"version":1,"action":"ping"}
        language = self.contact.with_name("interface-language.json")
        def fail_launch(path):
            self.fail("language ping launched application")
        for code in ("zh-Hans", "en", "ja", "zh-Hant", "ko"):
            language.write_text(json.dumps({"version":1,"language":code}))
            result = self.run_message(ping, launch=fail_launch)
            self.assertTrue(result["ok"])
            self.assertEqual(result["language"], code)
        for raw in ("", "{", "[]", '{"version":1,"language":"invalid"}'):
            language.write_text(raw)
            result = self.run_message(ping, launch=fail_launch)
            self.assertTrue(result["ok"])
            self.assertNotIn("language",result)
        self.assertFalse(self.inbox.exists())
    def test_viewport_capture(self):
        self.capture["mode"] = "viewport"
        self.capture["html"] = '<img src="data:image/png;base64,AA==">'
        result = self.run_message({"version":1,"action":"capture","capture":self.capture})
        self.assertTrue(result["ok"])
        self.assertEqual(json.loads((self.inbox / (result["id"] + ".json")).read_text())["mode"], "viewport")
    def test_wrong_origin_and_action(self):
        msg = {"version":1,"action":"capture","capture":self.capture}
        self.assertFalse(self.run_message(msg, origin="chrome-extension://unknown/")["ok"])
        self.assertFalse(self.run_message({"version":1,"action":"execute"})["ok"])
        self.assertFalse(self.inbox.exists())
    def test_bad_framing(self):
        for frame in (b"", struct.pack("=I",host.MAX_MESSAGE+1), struct.pack("=I",5)+b"{}"):
            self.assertFalse(self.run_message(frame=frame)["ok"])
    def test_failed_launch_keeps_capture(self):
        result = self.run_message({"version":1,"action":"capture","capture":self.capture},launch=lambda path: False)
        self.assertTrue(result["ok"]); self.assertFalse(result["opened"])
        self.assertEqual(len(list(self.inbox.glob("*.json"))),1)
    def test_production_host_routes_only_to_production_group(self):
        library = self.root / "Library"
        group = library / "Group Containers/group.com.ioant.clip"
        group.mkdir(parents=True)
        inbox, contact, language = host.production_paths(library)
        app = self.root / "Production.app"
        (app/"Contents/MacOS").mkdir(parents=True)
        exe=app/"Contents/MacOS/Clip"
        exe.write_text("fixture"); exe.chmod(0o700)
        info=app/"Contents/Info.plist"
        info.write_bytes(plistlib.dumps({"CFBundleIdentifier":"com.ioant.clip","CFBundleExecutable":"Clip","ClipCloudKitEnvironment":"Production","ClipCloudKitProduction":"YES"}))
        config={**self.config,"app_path":str(app),"environment":"production"}
        language.write_text(json.dumps({"version":1,"language":"ja"}))
        def message(value):
            raw=json.dumps(value).encode()
            result=io.BytesIO()
            host.serve(io.BytesIO(struct.pack("=I",len(raw))+raw),result,self.origin,config,inbox,lambda _:True,contact,language)
            return json.loads(result.getvalue()[4:])
        self.assertEqual(message({"version":1,"action":"ping"})["language"],"ja")
        self.assertEqual(json.loads(contact.read_text())["appPath"],str(app.resolve()))
        self.assertFalse(inbox.exists())
        result=message({"version":1,"action":"capture","capture":self.capture})
        self.assertTrue(result["ok"])
        self.assertTrue((inbox/(result["id"]+".json")).is_file())
        self.assertFalse((library/"Application Support/ioant-Note/CaptureInbox").exists())
        info.write_bytes(plistlib.dumps({"CFBundleIdentifier":"com.ioant.clip.macos","CFBundleExecutable":"Clip"}))
        self.assertFalse(message({"version":1,"action":"capture","capture":self.capture})["ok"])
        self.assertEqual(len(list(inbox.glob("*.json"))),1)
        with self.assertRaises(ValueError): host.production_paths(self.root/"unknown")
    def test_production_install_is_explicit_and_isolated(self):
        library=self.root/"Library"
        support=library/"Application Support"
        group=library/"Group Containers/group.com.ioant.clip"
        group.mkdir(parents=True)
        app=self.root/"Production.app"
        (app/"Contents").mkdir(parents=True)
        (app/"Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier":"com.ioant.clip","ClipCloudKitEnvironment":"Production","ClipCloudKitProduction":"YES"}))
        with self.assertRaises(ValueError): installer.install(app,support)
        with patch.object(installer.subprocess,"run") as verify:
            installer.install(app,support,environment="production")
            verify.assert_called_once()
        config=json.loads((support/"ioant-Clip/NativeMessaging/config.json").read_text())
        self.assertEqual(config["environment"],"production")
        self.assertTrue((group/"CaptureInbox-Production").is_dir())
        self.assertFalse((support/"ioant-Note").exists())
    def test_install_allowlist_and_app(self):
        app = self.root / "Note.app"
        (app / "Contents").mkdir(parents=True)
        with (app / "Contents/Info.plist").open("wb") as f:
            plistlib.dump({"CFBundleIdentifier":"com.ioant.clip.macos"},f)
        support = self.root / "Support"
        self.assertEqual(installer.install(app,support,("Google/Chrome","Microsoft Edge")),installer.extension_id())
        for browser in ("Google/Chrome","Microsoft Edge"):
            manifest=json.loads((support/browser/"NativeMessagingHosts/com.ioant.clip.capture.json").read_text())
            self.assertEqual(manifest["allowed_origins"],[self.origin])
            self.assertTrue(pathlib.Path(manifest["path"]).is_file())
            legacy=json.loads((support/browser/"NativeMessagingHosts/com.ioant.note.capture.json").read_text())
            self.assertEqual(legacy["name"],"com.ioant.note.capture")
            self.assertEqual(legacy["path"],manifest["path"])
            self.assertEqual(legacy["allowed_origins"],manifest["allowed_origins"])
        self.assertEqual(len(installer.extension_id()),32)

if __name__ == "__main__":
    unittest.main()
