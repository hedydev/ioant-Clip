from pathlib import Path
root=Path(__file__).resolve().parents[1]
engine=root/"BrowserExtension/CaptureEngine"
capture=(engine/"capture.js").read_text()
assets=(engine/"assets.js").read_text()
assert "queueVideo" not in capture and "queueVideo" not in assets
assert "data-ioant-media-file" not in capture and "data-ioant-media-file" not in assets
assert "data-ioant-media-direct" in capture and "observedMetadata" in capture
assert "node.mediaKeys" in capture
assert "RemoteMediaTransfer.fetch" in (root/"App/Features/Reader/ClipMediaDetail.swift").read_text()
print("PASS: metadata-only capture, explicit native media transfer")
