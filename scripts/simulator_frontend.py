"""Display an exact booted simulator using the installed Xcode frontend."""
from pathlib import Path
import subprocess
import uuid


def frontend_command(developer, udid):
    udid = str(uuid.UUID(udid)).upper()
    developer = Path(developer)
    hub = developer.parent / "Applications/DeviceHub.app"
    simulator = developer / "Applications/Simulator.app"
    if hub.is_dir():
        return ["/usr/bin/open", "-a", str(hub), f"devices://device/open?id={udid}"]
    if simulator.is_dir():
        return ["/usr/bin/open", "-a", str(simulator), "--args", "-CurrentDeviceUDID", udid]
    raise RuntimeError("Neither Device Hub nor Simulator.app found in selected Xcode")


def show_device(udid):
    developer = subprocess.check_output(
        ["/usr/bin/xcode-select", "-p"], text=True, timeout=15).strip()
    command = frontend_command(developer, udid)
    subprocess.run(command, check=True, timeout=30)
    print("Device UI open request accepted:", udid,
          "(window visibility requires visual confirmation)", flush=True)
