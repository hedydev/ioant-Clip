from pathlib import Path
root=Path(__file__).resolve().parents[1]
model=(root/"App/Features/Settings/ExtensionStatusModel.swift").read_text()
entry=(root/"App/Features/Settings/ExtensionStatusEntry.swift").read_text()
sidebar=(root/"App/Features/Library/LibrarySidebar.swift").read_text()
assert 'stateOfSafariExtension(withIdentifier: id)' in model
assert '#available(iOS 26.2, *)' in model
assert 'stateOfExtension(withIdentifier: id)' in model
assert 'previousContactShort' in model and 'unverifiedShort' in model
assert 'ExtensionStatusEntry(showingDetails: $extensionDetails)' in sidebar
assert 'onChange(of: phase)' in entry
assert 'onChange(of: showingDetails)' in entry
print("PASS: platform extension status entry and evidence contracts")

mobile=entry.split('// Match the adjacent native toolbar symbols.',1)[1].split('#endif',1)[0]
assert 'Image(systemName: "safari")' in mobile
assert '.font(.system(size: 18, weight: .medium))' in mobile
assert '.symbolRenderingMode(.monochrome)' in mobile
assert '.foregroundStyle(theme.action)' in mobile
assert '.frame(width: 28, height: 24)' in mobile
assert '.frame(width: 6, height: 6)' in mobile and '.padding(1)' in mobile
assert '.offset(' not in mobile and '.fixedSize(' not in mobile
assert '.fill(model.safariColor)' in mobile
assert '.accessibilityHidden(true)' in mobile and '.allowsHitTesting(false)' in mobile
assert '#if os(macOS)\n        .buttonStyle(.plain)\n        #endif' in entry
print("PASS: iOS native browser toolbar label, theme tint, in-bounds semantic status indicator")

mac=entry.split('HStack(alignment: .top, spacing: LayoutMetrics.small)',1)[1].split('// Match the adjacent native toolbar symbols.',1)[0]
assert 'Image(systemName: "safari")' in mac and 'puzzlepiece' not in entry
assert 'ClipControlMetrics.actionSymbol' in mac
assert '.foregroundStyle(theme.action)' in mac
assert '.fill(model.safariColor)' in mac and 'if initialRefreshComplete && !model.chromeRecentlyConnected {' in mac
assert 'if model.safari != .enabled && model.safari != .checking {' in mac
assert 'if model.shareStatus != .enabled && model.shareStatus != .checking {' in mac
assert 'if model.safari != .enabled && model.safari != .checking {' in mobile
assert 'Text(verbatim: language.localized("settings.extensions"))' in mac
assert 'initialRefreshComplete = true' in entry
print("PASS: macOS and iOS share browser symbol and theme tint, normal status rows and mobile green dot hidden; management entry retained")

settings=(root/"App/Features/Settings/ExtensionSettingsSection.swift").read_text()
assert '["-m","-A","-D","-vv","-i",id]' in model
assert 'com.ioant.clip.store.macos.' in model and 'com.ioant.clip.macos.' in model
assert 'share && elections == ["+"]' in model and 'share && elections == ["-"]' in model
assert 'registeredStatus(bundle: safariBundle' in model
assert 'model.shareSummary' in entry and 'model.shareColor' in entry
assert 'extensionPointIdentifier=com.apple.share-services' in settings
assert 'clip-open-share-settings' in settings
assert 'registrationRows(model.safariRegistrations)' in settings and 'registrationRows(model.shareRegistrations)' in settings
print("PASS: read-only all-version registry inspection, explicit Share election, settings jump and conservative fallback")
