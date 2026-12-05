import datetime
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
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
        self.assertIn("--environment Production --store-candidate",text)
        self.assertIn("ils-verify-package.py",text)
        options=m.export_options("TESTTEAM00","Apple Distribution: Fixture (TESTTEAM00)","Mac Installer Distribution: Fixture (TESTTEAM00)")
        self.assertEqual(options["destination"],"export")
        self.assertEqual(options["method"],"app-store-connect")
        self.assertEqual(options["iCloudContainerEnvironment"],"Production")
        self.assertFalse(options["manageAppVersionAndBuildNumber"])
    def test_mac_component_packaging_is_guarded(self):
        path=ROOT/"scripts/package-macos-store-candidate.py"
        spec=importlib.util.spec_from_file_location("mac_component",path)
        component=importlib.util.module_from_spec(spec);spec.loader.exec_module(component)
        script=(ROOT/"scripts/ils-build-store-candidate.sh").read_text()
        self.assertIn("package-macos-store-candidate.py",script)
        self.assertLess(script.index("package-macos-store-candidate.py"),script.index("pkgutil --check-signature"))
        self.assertEqual(script.count("xcodebuild -exportArchive"),1)
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)
            archive=out/"Clip.xcarchive"
            (archive/"Products/Applications/ioant-Clip-macOS.app").mkdir(parents=True)
            plan=out/"StoreSigningPlan.json"
            plan.write_text(json.dumps({"team":"TESTTEAM00","platform":"macos","identity":"distribution"}))
            args=(archive,out,"TESTTEAM00","0.1.0","1","distribution",plan,"installer")
            with patch.dict("os.environ",{},clear=True):
                with self.assertRaisesRegex(RuntimeError,"artifact-only"): component.package(*args)
            with patch.dict("os.environ",{"ILS_PUBLISH_MODE":"artifact-only","ILS_ENVIRONMENT":"Production","ILS_LANE":"macos-appstore"},clear=True), patch.object(component,"run_stage") as run, patch.object(component.subprocess,"check_output",return_value="fixture"), patch.object(component,"installer_identity",return_value="installer"):
                def produce(output,name,argv,timeout):
                    if name=="mac-component-build" or name=="mac-installer-sign": Path(argv[-1]).write_bytes(b"fixture")
                run.side_effect=produce
                result=component.package(*args)
                self.assertEqual(result,out/"store-export/ioant-Clip-macOS.pkg")
                self.assertEqual([c.args[1] for c in run.call_args_list],["mac-archive-verification","mac-component-build","mac-installer-sign"])
                self.assertFalse((out/"ils-result.json").exists())
                with self.assertRaisesRegex(RuntimeError,"overwrite"): component.package(*args)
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
    def test_apple_icloud_service_wildcard_is_profile_only(self):
        now=datetime.datetime.now(datetime.timezone.utc)
        team="TESTTEAM00";bundle="com.ioant.clip"
        for platform in ("ios","macos"):
            key="application-identifier" if platform=="ios" else "com.apple.application-identifier"
            e={key:team+"."+bundle,"com.apple.security.application-groups":[m.GROUP],
               "com.apple.developer.icloud-container-identifiers":[m.CONTAINER],
               "com.apple.developer.icloud-container-environment":["Production","Development"]}
            p={"ExpirationDate":now+datetime.timedelta(days=1),"Platform":["iOS" if platform=="ios" else "OSX"],"TeamIdentifier":[team]}
            for value,expected in (("*",True),(["CloudKit"],True),(None,False),("CloudKit",False),(["CloudDocuments"],False),(["*"],False),("CloudKit*",False)):
                with self.subTest(platform=platform,value=value):
                    self.assertEqual(m.profile_matches({**p,"Entitlements":{**e,"com.apple.developer.icloud-services":value}},team,bundle,platform,now),expected)
            for change in ({"com.apple.developer.icloud-container-identifiers":["*"]},
                           {"com.apple.developer.icloud-container-environment":["Development"]},
                           {"com.apple.security.application-groups":[]}):
                self.assertFalse(m.profile_matches({**p,"Entitlements":{**e,"com.apple.developer.icloud-services":"*",**change}},team,bundle,platform,now))
    def test_required_profiles_report_exact_missing_targets(self):
        team="TESTTEAM00"
        now=datetime.datetime.now(datetime.timezone.utc)
        platform="macos"
        def fixture(bundle):
            entitlements={"com.apple.application-identifier":team+"."+bundle,
                          "com.apple.security.application-groups":[m.GROUP]}
            if bundle == "com.ioant.clip":
                entitlements.update({"com.apple.developer.icloud-container-identifiers":[m.CONTAINER],
                                     "com.apple.developer.icloud-services":["CloudKit"],
                                     "com.apple.developer.icloud-container-environment":"Production"})
            return {"ExpirationDate":now+datetime.timedelta(days=1),"Platform":["OSX"],
                    "TeamIdentifier":[team],"Entitlements":entitlements}
        profiles=tuple(fixture(bundle) for bundle in m.IDS[platform])
        self.assertEqual(m.matching_profile_counts(profiles,team,platform,now),
                         dict.fromkeys(m.IDS[platform],1))
        with patch.object(m,"load_local_profiles",return_value=(profiles[:-1],0)):
            with self.assertRaisesRegex(RuntimeError,r"Missing matching local App Store profiles for macos: com\.ioant\.clip\.store\.macos\.share;"):
                m.require_profiles(team,platform)
        with patch.object(m,"load_local_profiles",return_value=(profiles,0)):
            m.require_profiles(team,platform)
        script=(ROOT/"scripts/ils-build-store-candidate.sh").read_text()
        self.assertLess(script.index("--require-profiles"),script.index("xcodegen generate"))
    def test_exact_common_distribution_identity_and_manual_plan(self):
        import hashlib
        now=datetime.datetime.now(datetime.timezone.utc)
        team="TESTTEAM00";platform="ios"
        identity="Apple Distribution: Fixture (TESTTEAM00)"
        cert=b"first";other=b"second"
        fp=hashlib.sha1(cert).hexdigest().upper()
        otherfp=hashlib.sha1(other).hexdigest().upper()
        profiles=[]
        for i,bundle in enumerate(m.IDS[platform],1):
            e={"application-identifier":team+"."+bundle,"com.apple.security.application-groups":[m.GROUP]}
            if bundle=="com.ioant.clip": e.update({"com.apple.developer.icloud-container-identifiers":[m.CONTAINER],"com.apple.developer.icloud-services":"*","com.apple.developer.icloud-container-environment":["Production","Development"]})
            profiles.append({"UUID":"00000000-0000-0000-0000-%012d"%i,"ExpirationDate":now+datetime.timedelta(days=1),"TeamIdentifier":[team],"Platform":["iOS"],"DeveloperCertificates":[cert],"Entitlements":e})
        identities={fp:identity,otherfp:identity}
        plan=m.signing_plan(profiles,team,platform,now,identities,identity)
        self.assertEqual(plan["fingerprint"],fp)
        self.assertEqual(len(plan["profiles"]),3)
        spec={"targets":{bundle:{"platform":"iOS","settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":bundle}}} for bundle in m.IDS[platform]}}
        result=m.apply_signing_plan(spec,plan)
        for bundle in m.IDS[platform]:
            self.assertEqual(result["targets"][bundle]["settings"]["base"]["PROVISIONING_PROFILE_SPECIFIER"],plan["profiles"][bundle])
            self.assertEqual(result["targets"][bundle]["settings"]["base"]["CODE_SIGN_IDENTITY"],fp)
        options=m.export_options(team,identity,"",plan)
        self.assertEqual(options["signingStyle"],"manual")
        self.assertEqual(options["signingCertificate"],fp)
        self.assertEqual(options["provisioningProfiles"],plan["profiles"])
        with self.assertRaisesRegex(RuntimeError,"Exactly one common"):
            m.signing_plan([{**p,"DeveloperCertificates":[cert,other]} for p in profiles],team,platform,now,identities,identity)
        exact=m.signing_plan([{**p,"DeveloperCertificates":[cert,other]} for p in profiles],team,platform,now,identities,identity,otherfp)
        self.assertEqual(exact["fingerprint"],otherfp)
        with self.assertRaisesRegex(RuntimeError,"No profile matches"):
            m.signing_plan(profiles,team,platform,now,identities,identity,otherfp)
        with self.assertRaisesRegex(RuntimeError,"Exactly one common"):
            m.signing_plan([*profiles[:-1],{**profiles[-1],"DeveloperCertificates":[other]}],team,platform,now,identities,identity)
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
            with self.assertRaises(RuntimeError):m.write_result(root/"ils-result.json",artifact,"ios","1.0.0","2",True)
            receipt=root/"commerce-validation-result.json"
            m.write_result(receipt,artifact,"ios","1.0.0","2",True)
            result=json.loads(receipt.read_text())
            self.assertTrue(result["commerce_validation"])
            self.assertFalse(result["publication_allowed"])
            self.assertEqual(result["store_product_id"],"com.ioant.clip.pro.lifetime")
    def test_installer_selection(self):
        team="TESTTEAM00";name="Mac Installer Distribution: Fixture ("+team+")"
        line='  1) '+ 'A'*40+' "'+name+'"'
        self.assertEqual(m.installer_identity(team,line),name)
        with self.assertRaises(RuntimeError):m.installer_identity("OTHERTEAM0",line)
if __name__=="__main__":unittest.main()
