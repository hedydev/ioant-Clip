import importlib.util, pathlib, tempfile, unittest
path = pathlib.Path(__file__).with_name("run_v2_registered_resume.py")
spec = importlib.util.spec_from_file_location("runner",path)
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

class GuardTests(unittest.TestCase):
    def device(self, **kwargs):
        return dict({"name":runner.NAME,"state":"Booted","isAvailable":True,
                     "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro","udid":"fixture"},**kwargs)
    def test_exact_owned_target(self):
        self.assertEqual(runner.select_device({"runtime":[self.device()]}),"fixture")
    def test_rejects_daily_shutdown_and_ambiguous(self):
        for devices in [[],[self.device(name="iPhone 18 Pro")],[self.device(state="Shutdown")],
                        [self.device(deviceTypeIdentifier="iPad")],[self.device(),self.device(udid="other")]]:
            with self.assertRaises(SystemExit):
                runner.select_device({"runtime":devices})
    def test_account_requires_both_markers(self):
        with tempfile.TemporaryDirectory() as root:
            path=pathlib.Path(root)/"result.txt"
            self.assertFalse(runner.result_ok(path))
            path.write_text("RESULT: PASS\n")
            self.assertFalse(runner.result_ok(path))
            path.write_text("CloudKit account status: available\nRESULT: PASS\n")
            self.assertTrue(runner.result_ok(path))

if __name__=="__main__":
    unittest.main()
