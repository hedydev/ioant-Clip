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
assert "StoredMediaDetail(reference: reference, title: media.title)" in detail
assert "AVPlayer(url: url)" in detail and "AVPlayer(url: file.url)" in detail
assert "RemoteMediaTransfer.fetch" in detail and ".fileExporter" in detail and "ShareLink" in detail
assert "if media.directURL == nil && media.embedded == nil {" in detail
assert 'ModalDescription(key: "reader.media.sourceOnly")' in detail and "Link(destination: url)" in detail
assert "if !media.isStream" in detail
assert "ExtensionSettingsSection" in (root/"App/Features/Settings/ExtensionSettingsSection.swift").read_text()
print("PASS: native media playback/export and source fallback retained; external media integration absent")

stored=(root/"App/Features/Reader/StoredMovieDetail.swift").read_text()
player=(root/"App/Features/Reader/NativeMediaPlayer.swift").read_text()
original=(root/"App/Features/Reader/ClipOriginalBlocks.swift").read_text()
assert "NativeMediaPlayer(player: player" in detail and "NativeMediaPlayer(player: player" in stored
assert "VideoPlayer(player: player)" in player and "Slider(value:" in player
assert "StoredMediaCard(reference: reference" in original
assert "next.play()" in stored and "player?.pause()" in stored
assert "LocalMediaPlayback.presentation" in stored
print("PASS: original and media views share native local audio/video playback")

video = player.split("struct NativeMediaPlayer: View",1)[1].split("private struct AudioMediaControls",1)[0]
assert "#if os(macOS)\n            MacNativeVideoView(player: player)\n            #else\n            VideoPlayer(player: player)" in video
assert "struct MacNativeVideoView: NSViewRepresentable" in video
assert "let view = AVPlayerView()" in video and "view.controlsStyle = .inline" in video
assert "view.player = nil" in video
print("PASS: macOS uses native AppKit AVPlayerView instead of crashing SwiftUI AVKit wrapper")
