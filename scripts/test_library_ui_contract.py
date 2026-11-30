from pathlib import Path
root = Path(__file__).resolve().parents[1]
library = (root/"App/Features/Library/LibraryView.swift").read_text()
sidebar = (root/"App/Features/Library/LibrarySidebar.swift").read_text()
row = (root/"App/Features/Library/ClipListRow.swift").read_text()
assert "addCapture: showCaptureActions" in library
assert 'accessibilityIdentifier("clip-add-capture")' in sidebar
assert "Button(action: addCapture)" in sidebar
assert "selected = nil\n        compactColumn = .detail" in library
assert "theme.columnSeparator(for: colorScheme)" in library
assert ".frame(width: 1 / max(displayScale, 1))" in library
assert ".font(.body.weight(.medium))" in row
assert ".font(.footnote)" in row and ".font(.caption)" in row
print("PASS: persistent add action, adaptive split separator and system typography contracts")
