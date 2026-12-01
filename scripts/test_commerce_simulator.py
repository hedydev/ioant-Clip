import unittest
from commerce_simulator import select_pair, verify_owned, REFERENCE
PHONE="com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"
GENERAL="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
SPECIAL="com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"
OWNED="A1234567-1234-4321-8888-1234567890AB"
NAME="Clip-Commerce-Isolated-fixture"
def fixture():
    return {"runtimes":[{"identifier":GENERAL,"isAvailable":True},{"identifier":SPECIAL,"isAvailable":True}],
            "devicetypes":[{"identifier":PHONE,"name":"iPhone 18 Pro"}],
            "devices":{GENERAL:[{"udid":REFERENCE,"name":"Daily iPhone","deviceTypeIdentifier":PHONE,"isAvailable":True},
                                {"udid":OWNED,"name":NAME,"deviceTypeIdentifier":PHONE,"isAvailable":True}],
                       SPECIAL:[]}}
class SimulatorTests(unittest.TestCase):
    def test_pair_is_known_compatible_not_newest_runtime(self):
        self.assertEqual(select_pair(fixture()), (PHONE,GENERAL))
    def test_missing_reference_fails_closed(self):
        data=fixture()
        data["devices"][GENERAL][0]["isAvailable"]=False
        with self.assertRaises(RuntimeError): select_pair(data)
    def test_only_owned_exact_device_is_eligible_for_cleanup(self):
        data=fixture()
        self.assertTrue(verify_owned(data,OWNED,NAME))
        self.assertFalse(verify_owned(data,REFERENCE,NAME))
        self.assertFalse(verify_owned(data,"Unable to create a device",NAME))
        self.assertFalse(verify_owned(data,OWNED,"Clip-Commerce-Isolated-other"))
        self.assertFalse(verify_owned(data,OWNED,"Daily iPhone"))
if __name__=="__main__":
    unittest.main()
