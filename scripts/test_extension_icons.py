"""Validate toolbar icons and Safari resource inclusion; no browser or user-data mutation."""
import json
from pathlib import Path
import struct
import sys
import zlib

ROOT = Path(__file__).resolve().parents[1]
SIZES = (16, 32, 48, 128)

def check_png(path, size):
    png = path.read_bytes()
    assert png[:8] == b"\x89PNG\r\n\x1a\n", path
    offset = 8
    data = bytearray()
    while offset < len(png):
        length = struct.unpack_from(">I", png, offset)[0]
        end = offset + 8 + length
        assert end + 4 <= len(png), path
        kind = png[offset+4:offset+8]
        payload = png[offset+8:end]
        assert zlib.crc32(kind + payload) == struct.unpack_from(">I", png, end)[0], path
        if kind == b"IHDR":
            assert struct.unpack(">IIBBBBB", payload) == (size, size, 8, 6, 0, 0, 0), path
        elif kind == b"IDAT":
            data.extend(payload)
        elif kind == b"IEND":
            assert end + 4 == len(png), path
            break
        offset = end + 4
    pixels = zlib.decompress(data)
    assert len(pixels) == size * (1 + 4 * size), path
    # Assets generated using PNG filter 0; require visible brand colors and transparent corners.
    rows = [pixels[i:i+1+4*size] for i in range(0, len(pixels), 1+4*size)]
    assert all(row[0] == 0 for row in rows), path
    colors = {tuple(row[i:i+4]) for row in rows for i in range(1, len(row), 4)}
    assert (0, 0, 0, 0) in colors and (249, 244, 231, 255) in colors, path
    assert (13, 43, 33, 255) in colors and (72, 211, 121, 255) in colors, path

def check_icons(directory):
    manifest = json.loads((directory / "manifest.json").read_text())
    expected = {str(size): f"Icons/icon-{size}.png" for size in SIZES}
    assert manifest["icons"] == expected, directory
    assert manifest["action"]["default_icon"] == expected, directory
    for size in SIZES:
        check_png(directory / expected[str(size)], size)
    print("PASS: extension toolbar and management PNG icons", directory.name)

if __name__ == "__main__":
    check_icons(ROOT / "BrowserExtension")
    if "--generated" in sys.argv:
        generated = ROOT / "GeneratedExtensions"
        spec = json.loads((generated / "project.yml").read_text())
        for platform in ("macOS", "iOS"):
            directory = generated / (platform + "Safari")
            check_icons(directory)
            manifest = json.loads((directory / "manifest.json").read_text())
            assert "key" not in manifest
            resources = spec["targets"]["ioant-Clip-" + platform + "-Safari"]["sources"]
            assert {"path": f"GeneratedExtensions/{platform}Safari/Icons", "type": "folder", "buildPhase": "resources"} in resources
        print("PASS: Safari generated resources and package configuration")
