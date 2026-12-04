#!/usr/bin/python3
"""One-shot Chromium native messaging host; never accepts commands or paths."""
import json
import os
import pathlib
import plistlib
import stat
import struct
import subprocess
import sys
import tempfile
import time
import uuid

MAX_CAPTURE = 32 * 1024 * 1024
MAX_MESSAGE = MAX_CAPTURE + 1024

def read_exact(stream, size):
    result = bytearray()
    while len(result) < size:
        part = stream.read(size - len(result))
        if not part:
            raise ValueError("Incomplete message.")
        result.extend(part)
    return bytes(result)

def receive(stream):
    length, = struct.unpack("=I", read_exact(stream, 4))
    if not 0 < length <= MAX_MESSAGE:
        raise ValueError("Message exceeds supported size.")
    return json.loads(read_exact(stream, length))

def reply(stream, value):
    payload = json.dumps(value, ensure_ascii=True).encode("utf-8")
    stream.write(struct.pack("=I", len(payload)))
    stream.write(payload)
    stream.flush()

def queue(message, inbox):
    if not isinstance(message, dict) or message.get("version") != 1 or message.get("action") != "capture":
        raise ValueError("Unsupported request.")
    capture = message.get("capture")
    if not isinstance(capture, dict) or type(capture.get("version")) is not int or capture["version"] != 1 or capture.get("mode") not in ("page", "selection", "answer", "viewport"):
        raise ValueError("Unsupported capture.")
    for field in ("title", "sourceURL", "html", "text"):
        if not isinstance(capture.get(field), str):
            raise ValueError("Invalid capture field.")
    if not capture["html"].strip() and not capture["text"].strip():
        raise ValueError("Empty capture.")
    if "truncated" in capture and capture["truncated"] is not None and type(capture["truncated"]) is not bool:
        raise ValueError("Invalid truncation flag.")
    data = json.dumps(capture, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if len(data) > MAX_CAPTURE:
        raise ValueError("Capture exceeds 32 MiB.")
    inbox.mkdir(parents=True, exist_ok=True, mode=0o700)
    info = inbox.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077:
        raise ValueError("Unsafe capture directory permissions.")
    capture_id = str(uuid.uuid4())
    target = inbox / (capture_id + ".json")
    fd, temp = tempfile.mkstemp(prefix=".incoming-", dir=inbox)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp, target)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)
    return capture_id

def production_paths(library):
    # The group is created by the signed app/extension, not the external host.
    # Never derive an inbox path from a browser message or a supplied config path.
    root = library / "Group Containers" / "group.com.ioant.clip"
    if root.is_symlink() or not root.is_dir() or root.stat().st_uid != os.getuid():
        raise ValueError("Production App Group unavailable.")
    return (root / "CaptureInbox-Production", root / "production-chrome-contact.json",
            root / "production-interface-language.json")

def record_contact(path, production_target=None):
    # Diagnostic evidence only; no capture data, URLs or account information.
    if path is None:
        return
    fd, temporary = tempfile.mkstemp(prefix=".contact-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            value = {"version": 1, "unixSeconds": time.time()}
            if production_target is not None:
                value.update({"environment": "Production", "appPath": production_target})
            json.dump(value, stream)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)

def read_language(path):
    try:
        if path is None or path.is_symlink() or not path.is_file() or path.stat().st_size > 256:
            return None
        value = json.loads(path.read_text())
        language = value.get("language")
        if value.get("version") == 1 and language in ("en", "zh-Hans", "zh-Hant", "ja", "ko"):
            return language
    except (OSError, ValueError, AttributeError, TypeError):
        pass
    return None

def app_state(config):
    # A configured local bundle, not a process or global installation scan.
    try:
        app = pathlib.Path(config["app_path"])
        if not app.is_absolute() or app.suffix != ".app":
            return "invalid"
        if not app.is_dir():
            return "missing"
        with (app / "Contents/Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
        executable = info.get("CFBundleExecutable")
        environment = config.get("environment", "development")
        if environment not in ("development", "production"):
            return "invalid"
        expected_bundle = "com.ioant.clip" if environment == "production" else "com.ioant.clip.macos"
        if environment == "production" and (info.get("ClipCloudKitEnvironment") != "Production" or info.get("ClipCloudKitProduction") != "YES"):
            return "invalid"
        if (info.get("CFBundleIdentifier") != expected_bundle or
            not isinstance(executable, str) or not executable or pathlib.Path(executable).name != executable or executable in (".", "..")):
            return "invalid"
        binary = app / "Contents/MacOS" / executable
        return "available" if binary.is_file() and os.access(binary, os.X_OK) else "invalid"
    except (OSError, ValueError, KeyError, TypeError, plistlib.InvalidFileException):
        return "invalid"

def serve(input_stream, output_stream, origin, config, inbox, launch, contact_path=None, language_path=None):
    try:
        if origin not in config["allowed_origins"]:
            raise ValueError("Extension origin is not authorized.")
        environment = config.get("environment", "development")
        if environment not in ("development", "production"):
            raise ValueError("Unknown capture environment.")
        production = environment == "production"
        message = receive(input_stream)
        state = app_state(config)
        # The old development host retains its existing durable queue behavior.
        # A production target must be verified before either a receipt or capture.
        target = None
        if production:
            if state != "available":
                if message == {"version": 1, "action": "ping"}:
                    reply(output_stream, {"ok": True, "state": "reachable", "version": 1, "appState": state})
                    return
                raise ValueError("Production target not available.")
            target = str(pathlib.Path(config["app_path"]).resolve(strict=True))
            if contact_path is None or language_path is None:
                raise ValueError("Production group routing unavailable.")
        if message == {"version": 1, "action": "ping"}:
            try:
                record_contact(contact_path, target)
            except OSError:
                if production:
                    raise
            response = {"ok": True, "state": "reachable", "version": 1, "appState": state}
            language = read_language(language_path if production else (contact_path.with_name("interface-language.json") if contact_path else None))
            if language:
                response["language"] = language
            reply(output_stream, response)
            return
        capture_id = queue(message, inbox)
        try:
            record_contact(contact_path, target)
        except OSError:
            pass  # Diagnostics cannot invalidate a successfully queued capture.
        try:
            opened = launch(config["app_path"])
        except Exception:
            opened = False
        reply(output_stream, {"ok": True, "state": "queued", "id": capture_id, "opened": bool(opened)})
    except (ValueError, UnicodeError, KeyError, TypeError):
        reply(output_stream, {"ok": False, "error": "error_native"})
    except OSError:
        reply(output_stream, {"ok": False, "error": "error_native"})

def launch(path):
    return subprocess.run(["/usr/bin/open", "-g", "-a", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8).returncode == 0

def main():
    os.umask(0o077)
    config = json.loads(pathlib.Path(__file__).with_name("config.json").read_text())
    library = pathlib.Path.home() / "Library"
    try:
        if config.get("environment", "development") == "production":
            inbox, contact, language = production_paths(library)
        else:
            inbox = library / "Application Support/ioant-Note/CaptureInbox"
            contact = pathlib.Path(__file__).with_name("last-contact.json")
            language = None
    except (OSError, ValueError):
        # Fail closed, never fall back to the daily library.
        reply(sys.stdout.buffer, {"ok": False, "error": "error_native"})
        return
    serve(sys.stdin.buffer, sys.stdout.buffer, sys.argv[1] if len(sys.argv) > 1 else "", config, inbox, launch, contact, language)

if __name__ == "__main__":
    main()
