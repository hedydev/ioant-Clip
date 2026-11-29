import tempfile
import unittest
from pathlib import Path
from simulator_frontend import frontend_command
from run_ipad_review import find_device, UDID


class FrontendTests(unittest.TestCase):
    def test_xcode27_exact_device_url(self):
        with tempfile.TemporaryDirectory() as d:
            developer = Path(d) / "Contents/Developer"
            (developer.parent / "Applications/DeviceHub.app").mkdir(parents=True)
            self.assertEqual(frontend_command(developer, UDID)[-1], f"devices://device/open?id={UDID}")

    def test_legacy_simulator_exact_device(self):
        with tempfile.TemporaryDirectory() as d:
            developer = Path(d) / "Contents/Developer"
            (developer / "Applications/Simulator.app").mkdir(parents=True)
            self.assertEqual(frontend_command(developer, UDID)[-2:], ["-CurrentDeviceUDID", UDID])

    def test_missing_frontend_fails(self):
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(RuntimeError):
                frontend_command(Path(d), UDID)

    def test_exact_device_only(self):
        inventory = {"devices": {"runtime": [
            {"name":"iPad Pro 13-inch (M5)", "udid":UDID, "isAvailable":True},
            {"name":"iPhone", "udid":"other", "isAvailable":True}]}}
        self.assertEqual(find_device(inventory)[1]["udid"], UDID)
        inventory["devices"]["runtime"][0]["isAvailable"] = False
        with self.assertRaises(RuntimeError):
            find_device(inventory)


if __name__ == "__main__":
    unittest.main()
