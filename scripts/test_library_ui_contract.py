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

assert ".scrollContentBackground(.hidden)" in sidebar
assert sidebar.count(".listRowBackground(Color.clear)") == 2
assert ".listStyle(.plain)" in sidebar and ".onAppear { loadMore(after: note.id) }" in sidebar
print("PASS: macOS list inherits native sidebar material, including loading and empty states")

metrics = (root/"App/DesignSystem/LayoutMetrics.swift").read_text()
filters = (root/"App/Features/Library/LibraryFilters.swift").read_text()
selection = (root/"App/Features/Library/LibrarySelectionBar.swift").read_text()
appearance = (root/"App/Features/Settings/AppearanceSettingsSection.swift").read_text()
assert "static let actionTarget: CGFloat = 44" in metrics and "static let actionTarget: CGFloat = 28" in metrics
assert "static let actionSymbol: CGFloat = 20" in metrics and "static let actionSymbol: CGFloat = 16" in metrics
assert "@ScaledMetric(relativeTo: .body)" in metrics
assert ".frame(minWidth: ClipControlMetrics.actionTarget, minHeight: ClipControlMetrics.actionTarget)" in metrics
assert ".contentShape(Rectangle())" in metrics
assert ".clipActionLabel()" in filters and "minHeight: ClipControlMetrics.actionTarget" in filters
header=sidebar.split("private var collectionHeader:",1)[1].split("private func toggleSelection",1)[0]
assert header.count(".clipActionLabel()") == 3
assert selection.count(".clipActionLabel()") == 3
assert "ThemePreview()" in appearance and "settings.appearance.description" not in appearance and "settings.appearance.reset" not in appearance
assert "Picker(selection: $theme.appearance)" in appearance and "theme.accent = accent" in appearance
print("PASS: platform action sizing and appearance preview settings contract")

assert "LibraryLayoutMetrics.contentInset" in sidebar and "LibraryLayoutMetrics.contentInset" in row and "LibraryLayoutMetrics.contentInset" in filters
assert 'contentMargins(.horizontal, 0, for: .scrollContent)' in sidebar
assert 'Image(systemName: "chevron.down")' in filters and "row(selection)" not in filters
print("PASS: unified library content inset and simplified compact filter")

assert 'case .localOnly,.withdrawn,.deleted: return nil' in row
assert '"internaldrive"' not in row
assert 'case .synchronized: return ("icloud","sync.v2.synced")' in row
assert 'case .localChanges: return ("icloud.and.arrow.up","sync.v2.localChanges")' in row
assert 'CloudActivityIcon(stage:cloudActivity)' in row
assert 'case .stalePending,.reconciliationRequired: return ("exclamationmark.icloud","sync.v2.reconcileNeeded")' in row
print("PASS: local-only clips have no storage icon; cloud progress and exceptional states remain")

assert 'private var filterHeader: some View' in filters
assert filters.count('                filterHeader') == 2
assert 'Text("tags.title")' not in filters and 'ellipsis.circle' not in filters
assert 'private var desktopRows: [TagFilter] { [.all, .untagged] + shortcuts }' in filters
assert 'ForEach(desktopRows, id: \\.self)' in filters
assert 'Text(count(filter), format: .number)' in filters
assert 'ForEach(filters, id: \\.self)' in filters
assert 'title(selection).font(.body).lineLimit(1)' in filters
assert '.menuStyle(.borderlessButton)' in filters
print("PASS: shared iOS/macOS filter header, always available menu and unchanged desktop vertical rows")
