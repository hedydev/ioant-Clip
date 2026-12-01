import datetime
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location("preflight",ROOT/"scripts/store_signing_preflight.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
class CandidateTests(unittest.TestCase):
    def test_export_is_local_and_guarded(self):
        script=ROOT/"scripts/ils-build-store-candidate.sh"
        subprocess.run(["bash","-n",str(script)],check=True)
        for mode in ("macos-appstore","ios-appstore"):
            result=subprocess.run(["bash",str(script),mode],env={"PATH":"/usr/bin:/bin"},capture_output=True,text=True)
            self.assertNotEqual(result.returncode,0)
            self.assertIn("artifact-only",result.stderr)
        text=script.read_text()
        for word in ("-allowProvisioningUpdates","-allowProvisioningDeviceRegistration","simctl install","altool","notarytool","ILS_TOKEN_FILE","push.sh"):
            self.assertNotIn(word,text)
        self.assertIn("--environment Production",text)
        self.assertIn("ils-verify-package.py",text)
        options=m.export_options("TESTTEAM00","Apple Distribution: Fixture (TESTTEAM00)","Mac Installer Distribution: Fixture (TESTTEAM00)")
        self.assertEqual(options["destination"],"export")
        self.assertEqual(options["method"],"app-store-connect")
        self.assertEqual(options["iCloudContainerEnvironment"],"Production")
        self.assertFalse(options["manageAppVersionAndBuildNumber"])
    def test_profile_matching(self):
        now=datetime.datetime.now(datetime.timezone.utc)
        team="TESTTEAM00";bundle="com.ioant.clip"
        e={"application-identifier":team+"."+bundle,"com.apple.security.application-groups":[m.GROUP],"com.apple.developer.icloud-container-identifiers":[m.CONTAINER],"com.apple.developer.icloud-services":["CloudKit"],"com.apple.developer.icloud-container-environment":"Production"}
        p={"ExpirationDate":now+datetime.timedelta(days=1),"Platform":["iOS"],"TeamIdentifier":[team],"Entitlements":e}
        self.assertTrue(m.profile_matches(p,team,bundle,"ios",now))
        self.assertFalse(m.profile_matches(p,team,bundle,"macos",now))
        self.assertFalse(m.profile_matches({**p,"ProvisionedDevices":["fixture"]},team,bundle,"ios",now))
        self.assertFalse(m.profile_matches({**p,"ExpirationDate":now},team,bundle,"ios",now))
        self.assertFalse(m.profile_matches(p,team,bundle+".store.ios.share","ios",now))
    def test_result_contract(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);artifact=root/"Clip.ipa";artifact.write_bytes(b"fixture")
            path=root/"ils-result.json";m.write_result(path,artifact,"ios","0.1.0","1")
            data=json.loads(path.read_text())
            self.assertEqual(data["environment"],"Production")
            self.assertEqual(data["bundle_id"],"com.ioant.clip")
            self.assertEqual(data["lane"],"ios-appstore")
            self.assertNotIn("submission_result",data)
            self.assertEqual(len(data["sha256"]),64)
    def test_installer_selection(self):
        team="TESTTEAM00";name="Mac Installer Distribution: Fixture ("+team+")"
        line='  1) '+ 'A'*40+' "'+name+'"'
        self.assertEqual(m.installer_identity(team,line),name)
        with self.assertRaises(RuntimeError):m.installer_identity("OTHERTEAM0",line)
if __name__=="__main__":unittest.main()
