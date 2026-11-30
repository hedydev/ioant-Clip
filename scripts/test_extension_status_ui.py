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
