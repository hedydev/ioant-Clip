from pathlib import Path
root=Path(__file__).resolve().parents[1]
web=(root/"App/Platform/WebKit/PreviewWebView.swift").read_text()
html=(root/"App/Platform/WebKit/HTMLPreview.swift").read_text()
assets=(root/"Sources/ClipCore/Persistence/V2/ClipAssetStore.swift").read_text()
assert "didCommit navigation" in web and "DOMContentLoaded" in web
assert "documentGeneration == generation" in web and "firstDisplayTask?.cancel()" in web
assert "try await PreviewGeometry.fitToViewport(of: view)" in web
assert "if self.navigationFinished && !self.firstDisplayDelivered" in web
assert "config.defaultWebpagePreferences.allowsContentJavaScript = false" in web
assert "config.websiteDataStore = .nonPersistent()" in web
assert "reuseWarmReader: Bool = false" in web and "ReaderWebViewWarmup.view = nil" in web
assert "onFirstDisplay: onSize == nil" in html
assert "if success && onSize == nil { return }" in html
assert "guard actual == reference else { throw Failure.corruptAsset }" in assets
print("PASS: early standalone display is generation-scoped; offline CSP, final export readiness and asset integrity retained")
