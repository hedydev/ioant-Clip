import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT=pathlib.Path(__file__).resolve().parent
RUNNER=ROOT/"run_commerce_stage.py"

class StageTests(unittest.TestCase):
    def test_pass_and_log(self):
        with tempfile.TemporaryDirectory() as root:
            log=pathlib.Path(root)/"ok.log"
            result=subprocess.run([sys.executable,str(RUNNER),"fixture","5",str(log),sys.executable,"-c","print('PASS: fixture')"],capture_output=True,text=True,timeout=10)
            self.assertEqual(result.returncode,0)
            self.assertIn("fixture.passed",result.stdout)
            self.assertIn("PASS: fixture",log.read_text())
    def test_error_propagates(self):
        with tempfile.TemporaryDirectory() as root:
            log=pathlib.Path(root)/"fail.log"
            result=subprocess.run([sys.executable,str(RUNNER),"fixture","5",str(log),sys.executable,"-c","print('error: deliberate'); raise SystemExit(3)"],capture_output=True,text=True,timeout=10)
            self.assertEqual(result.returncode,3)
            self.assertIn("error: deliberate",result.stdout)
    def test_bounded_timeout(self):
        with tempfile.TemporaryDirectory() as root:
            log=pathlib.Path(root)/"slow.log"
            result=subprocess.run([sys.executable,str(RUNNER),"fixture","1",str(log),sys.executable,"-c","import time; print('STOREKIT_STAGE fixture.child',flush=True); time.sleep(30)"],capture_output=True,text=True,timeout=10)
            self.assertEqual(result.returncode,124)
            self.assertIn("fixture.timeout",result.stdout)

if __name__=="__main__": unittest.main()
