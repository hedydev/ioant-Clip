"""Regression: native media only; no external resolver/server in the client."""
import json
from pathlib import Path
root=Path(__file__).resolve().parents[1]
for path in (root/"App").rglob("*.swift"):
    source=path.read_text()
    for forbidden in ("LocalMediaEngine","MediaEngineAnalysisSection","MediaEngineSource","MediaServerClient","MediaServerConfiguration","MediaServerSettingsSection","MediaEngineSettingsSection","ioant.clip.mediaEngine","ioant.clip.mediaServer","yt-dlp","18765"):
        assert forbidden not in source,(path,forbidden)
catalog=json.loads((root/"App/Localization/Localizable.xcstrings").read_text())["strings"]
assert not any(k.startswith(("mediaEngine.","mediaServer.")) for k in catalog)
detail=(root/"App/Features/Reader/ClipMediaDetail.swift").read_text()
assert "StoredMovieDetail(reference: reference)" in detail
assert "AVPlayer(url: url)" in detail and "AVPlayer(url: file.url)" in detail
assert "RemoteMediaTransfer.fetch" in detail and ".fileExporter" in detail and "ShareLink" in detail
assert "if media.directURL == nil && media.embedded == nil {" in detail
assert 'ModalDescription(key: "reader.media.sourceOnly")' in detail and "Link(destination: url)" in detail
assert "if !media.isStream" in detail
assert "ExtensionSettingsSection" in (root/"App/Features/Settings/ExtensionSettingsSection.swift").read_text()
print("PASS: native media playback/export and source fallback retained; external media integration absent")
