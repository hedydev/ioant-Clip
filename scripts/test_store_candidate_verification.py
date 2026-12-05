#!/usr/bin/env python3
"""Synthetic metadata/entitlement tests; no signing, installation or cloud traffic."""
import copy
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("clip_store_verify", ROOT/"scripts/ils-verify-package.py")
verify = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verify)

class StoreVerificationTests(unittest.TestCase):
    def test_runtime_environment_and_update_channel(self):
        for mac in (True, False):
            info = {"ITSAppUsesNonExemptEncryption":False, "ClipCloudKitEnvironment":"Production", "ClipCloudKitProduction":"YES",
                    "ClipCloudKitDevelopment":"NO", "ClipUpdateChannel":"mac-app-store" if mac else "ios-app-store",
                    "ClipUpdateFeedURL":"https://clip.ioant.com/updates.json"}
            if mac:
                info["LSApplicationCategoryType"]="public.app-category.productivity"
                with self.assertRaises(RuntimeError):
                    verify.check_store_info({**info,"LSApplicationCategoryType":"public.app-category.utilities"},mac)
            verify.check_store_info(info, mac)
            verify.check_store_info({**info,"ClipStoreProductID":"com.ioant.clip.pro.lifetime"},mac,commerce_validation=True)
            for product in (None,"","com.ioant.clip.pro.fake"):
                with self.assertRaises(RuntimeError):
                    verify.check_store_info({**info,"ClipStoreProductID":product},mac,commerce_validation=True)
            with self.assertRaises(RuntimeError):
                verify.check_store_info({k:v for k,v in info.items() if k!="ITSAppUsesNonExemptEncryption"},mac)
            for key,value in (("ITSAppUsesNonExemptEncryption",True),("ITSAppUsesNonExemptEncryption","NO"),("ClipCloudKitEnvironment","Development"),("ClipCloudKitProduction","NO"),
                              ("ClipCloudKitDevelopment","YES"),("ClipUpdateChannel","macos-test"),
                              ("ClipUpdateFeedURL","https://example.invalid/feed"),("ClipStoreProductID","com.ioant.clip.pro.lifetime")):
                with self.subTest(mac=mac, key=key), self.assertRaises(RuntimeError):
                    verify.check_store_info({**info,key:value}, mac)

    def test_main_store_signing_fails_closed(self):
        for mac in (True, False):
            bundle = "com.ioant.clip"
            key = "com.apple.application-identifier" if mac else "application-identifier"
            identity = "Apple Distribution: Fixture"
            details = {"Authority":identity}
            signed = {key:"TESTTEAM00."+bundle,"com.apple.security.app-sandbox":mac,
                      "com.apple.developer.icloud-container-environment":"Production",
                      "com.apple.developer.icloud-services":["CloudKit"]}
            profile = {"Entitlements":{"com.apple.developer.icloud-container-environment":["Development","Production"],
                       "com.apple.developer.icloud-container-identifiers":[verify.CONTAINER],
                       "com.apple.developer.icloud-services":"*"}}
            verify.check_store_signing(signed,profile,mac,bundle,identity,details,True)
            for invalid in ("*",["*"],None,["CloudDocuments"],"CloudKit"):
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing({**signed,"com.apple.developer.icloud-services":invalid},profile,mac,bundle,identity,details,True)
            for invalid in (None,["CloudDocuments"],["*"],"CloudKit"):
                bad=copy.deepcopy(profile)
                bad["Entitlements"]["com.apple.developer.icloud-services"]=invalid
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing(signed,bad,mac,bundle,identity,details,True)
            for change in ({key:"TESTTEAM00.wrong"}, {"get-task-allow":True},
                           {"com.apple.security.get-task-allow":True},
                           {"com.apple.developer.icloud-container-environment":"Development"}):
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing({**signed,**change},profile,mac,bundle,identity,details,True)
            if mac:
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing({**signed,"com.apple.security.app-sandbox":False},profile,mac,bundle,identity,details,True)
            for change in ({"ProvisionedDevices":["fixture"]},{"ProvisionsAllDevices":True}):
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing(signed,{**profile,**change},mac,bundle,identity,details,True)
            for change in ({"get-task-allow":True},{"com.apple.developer.icloud-container-environment":"Development"},
                           {"com.apple.developer.icloud-container-identifiers":["iCloud.example"]}):
                bad = copy.deepcopy(profile)
                bad["Entitlements"].update(change)
                with self.assertRaises(RuntimeError):
                    verify.check_store_signing(signed,bad,mac,bundle,identity,details,True)
            with self.assertRaises(RuntimeError):
                verify.check_store_signing(signed,profile,mac,bundle,"Apple Development: Fixture",details,True)

    def test_extensions_do_not_receive_cloud_access(self):
        bundle = "com.ioant.clip.store.macos.safari"
        identity = "3rd Party Mac Developer Application: Fixture"
        signed = {"com.apple.application-identifier":"TESTTEAM00."+bundle,
                  "com.apple.security.app-sandbox":True}
        details = {"Authority":identity}
        profile = {"Entitlements":{}}
        verify.check_store_signing(signed,profile,True,bundle,identity,details,False)
        for key in ("com.apple.developer.icloud-services","com.apple.developer.icloud-container-identifiers",
                    "com.apple.developer.icloud-container-environment"):
            with self.assertRaises(RuntimeError):
                verify.check_store_signing({**signed,key:"unexpected"},profile,True,bundle,identity,details,False)
        with self.assertRaises(RuntimeError):
            verify.check_store_signing(signed,profile,True,bundle,identity,{"Authority":"Other"},False)

if __name__ == "__main__":
    unittest.main()
