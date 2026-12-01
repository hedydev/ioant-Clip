#!/usr/bin/env python3
"""Use an existing known-good simulator pair without operating on that device."""
import json
import subprocess
import sys
import uuid

REFERENCE = "614FDA13-6198-452B-A6B2-94AA5591B30A"

def select_pair(inventory, reference=REFERENCE):
    available = {r["identifier"] for r in inventory["runtimes"]
                 if r.get("isAvailable") and r["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")}
    types = {d["identifier"]: d for d in inventory["devicetypes"]}
    for runtime, devices in inventory["devices"].items():
        for device in devices:
            if device["udid"] != reference or not device.get("isAvailable"):
                continue
            kind = device.get("deviceTypeIdentifier")
            if runtime not in available or kind not in types or not types[kind]["name"].startswith("iPhone "):
                raise RuntimeError("Designated reference is not an available iPhone/runtime pair")
            return kind, runtime
    raise RuntimeError("Designated daily iPhone unavailable; no simulator created")

def valid_uuid(value):
    try:
        return str(uuid.UUID(value)).upper() == value.upper()
    except (ValueError, AttributeError):
        return False

def verify_owned(inventory, udid, name):
    if not valid_uuid(udid) or not name.startswith("Clip-Commerce-Isolated-") or udid.upper() == REFERENCE:
        return False
    matches = [d for devices in inventory["devices"].values() for d in devices
               if d["udid"].upper() == udid.upper()]
    return len(matches) == 1 and matches[0]["name"] == name

def inventory():
    return json.loads(subprocess.check_output(["/usr/bin/xcrun","simctl","list","-j"], timeout=30))

def main():
    if sys.argv[1:] == ["select"]:
        print(*select_pair(inventory()))
    elif len(sys.argv) == 4 and sys.argv[1] == "verify":
        if not verify_owned(inventory(), sys.argv[2], sys.argv[3]):
            raise SystemExit("Simulator ownership could not be verified; refusing mutation")
    else:
        raise SystemExit("Expected select or verify UDID NAME")

if __name__ == "__main__":
    main()
