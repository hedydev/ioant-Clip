"""Exercise activation schema gate without accessing real user data."""
import json, os, pathlib, sqlite3, subprocess, sys, tempfile, unittest

SCRIPT = pathlib.Path(__file__).with_name("verify_v2_library.py").resolve()
BASE = {"clips","clip_parts","clip_tags","tag_colors","assets","part_assets","capture_receipts"}
CLOUD = {"cloud_intents","cloud_intent_assets","cloud_active_account","cloud_dispatches",
         "cloud_local_deletions","cloud_conflict_copies","cloud_acknowledged","tag_definitions","tag_suggestion_dismissals"}

class VerificationTests(unittest.TestCase):
    def run_fixture(self, tables, version=2):
        with tempfile.TemporaryDirectory() as home:
            db = pathlib.Path(home)/"Library/Application Support/ioant-Clip-V2/library-v2.sqlite3"
            db.parent.mkdir(parents=True)
            with sqlite3.connect(db) as c:
                c.execute("PRAGMA user_version="+str(version))
                for name in tables:
                    c.execute("CREATE TABLE "+name+" (id TEXT PRIMARY KEY)")
                if "clips" in tables:
                    c.execute("INSERT INTO clips VALUES ('fixture')")
            env = dict(os.environ, HOME=home)
            return subprocess.run([sys.executable,str(SCRIPT)],env=env,capture_output=True,text=True)
    def test_full_schema_ready(self):
        result = self.run_fixture(BASE|CLOUD)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertTrue(json.loads(result.stdout)["v2Ready"])
        self.assertEqual(json.loads(result.stdout)["v2IDs"],["fixture"])
    def test_older_schema_preserves_ids_without_claiming_ready(self):
        result = self.run_fixture(BASE)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertFalse(json.loads(result.stdout)["v2Ready"])
        self.assertEqual(json.loads(result.stdout)["v2IDs"],["fixture"])
    def test_unknown_missing_and_wrong_version_fail(self):
        for tables,version in [(BASE|{"unknown"},2),(BASE-{"clips"},2),(BASE|CLOUD,3)]:
            self.assertNotEqual(self.run_fixture(tables,version).returncode,0)
if __name__ == "__main__":
    unittest.main()
