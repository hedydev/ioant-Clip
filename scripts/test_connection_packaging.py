import json, pathlib, subprocess, sys
root=pathlib.Path(__file__).resolve().parents[1]
subprocess.run([sys.executable,str(root/"scripts/prepare_capture_extensions.py")],check=True)
for platform in ("macOS","iOS"):
    dest=root/"GeneratedExtensions"/(platform+"Safari")
    manifest=json.loads((dest/"manifest.json").read_text())
    assert "background" not in manifest and "alarms" not in manifest["permissions"]
    assert not (dest/"Background").exists()
subprocess.run([sys.executable,str(root/"scripts/test_ils_integration.py")],check=True)
print("PASS: Chrome worker packaged by ILS and excluded from Safari")
