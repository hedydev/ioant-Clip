from pathlib import Path
import plistlib,json,subprocess
root=Path(__file__).resolve().parents[1]
section=(root/"App/Features/Settings/ExtensionSettingsSection.swift").read_text()
assert section.index('details("Safari"')<section.index('details("Chrome"')<section.index('details("Share"')
assert "openApplication(at:url,configuration:configuration)" in section
assert "try await SFSafariApplication.showPreferencesForExtension" in section and "safariManualPath" in section
model=(root/"App/Features/Settings/ExtensionStatusModel.swift").read_text()
assert 'shareEmbedded = embedded.contains' in model
macshare=(root/"Extensions/Share/MacShareViewController.swift").read_text()
assert "SharedCaptureInbox.enqueue(data)" in macshare and "ShareCaptureComposer" in macshare
assert "@objc private func saveCapture()" in macshare
info=plistlib.loads((root/"Config/MacShareExtension-Info.plist").read_bytes())
assert info["NSExtension"]["NSExtensionPointIdentifier"]=="com.apple.share-services"
assert info["NSExtension"]["NSExtensionPrincipalClass"].endswith(".MacShareViewController")
print("PASS: Safari/Chrome/Share ordering, Safari error path and Mac Share capture contract")
