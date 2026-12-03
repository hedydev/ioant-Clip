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
rows=filters.split("private var desktopRows: [TagFilter]",1)[1].split("var body: some View",1)[0]
assert "return [.untagged] + shortcuts" in rows.split("#else",1)[0]
assert "return [.all, .untagged] + shortcuts" in rows.split("#else",1)[1]
assert 'private var filters: [TagFilter] { [.all, .untagged] + store.allTags.map(TagFilter.tag) }' in filters
assert 'ForEach(desktopRows, id: \\.self)' in filters
assert 'Text(count(filter), format: .number)' in filters
assert 'ForEach(filters, id: \\.self)' in filters
assert 'title(selection).font(.body).lineLimit(1)' in filters
selector=filters.split("private var filterSelector: some View",1)[1].split("private func isSelected",1)[0]
mac=selector.split("#if os(macOS)",1)[1].split("#else",1)[0]
assert "Button { setFilterPresented(!filterPresented) }" in mac and ".buttonStyle(.plain)" in mac
assert ".popover(" not in filters and "Menu {" not in mac
assert "desktopFilterHeader" in filters
inline=filters.split("private var desktopFilterHeader: some View",1)[1].split("private func isSelected",1)[0]
assert inline.index("filterHeader") < inline.index("if filterPresented") < inline.index("desktopFilterChoices")
assert "MacFilterDismissMonitor(active: filterPresented)" in inline
assert "theme.selectedFilter" in inline and "theme.panelSurface" in inline
assert 'Text(count(filter), format: .number)' in inline
assert '.monospacedDigit()' in inline and '.opacity(isSelected(filter) ? 1 : 0)' in inline
assert 'count(' not in filters.split("private var filterLabel: some View",1)[1].split("private var editButton",1)[0]
assert "NSEvent.addLocalMonitorForEvents" in filters and "NSEvent.removeMonitor" in filters
assert "event.keyCode == 53" in filters and "return event" in filters
assert 'Text(verbatim: language.localized("library.all"))' in filters
assert 'Text(verbatim: language.localized("library.untagged"))' in filters
header=filters.split("private var filterHeader: some View",1)[1].split("private var editButton",1)[0]
assert "filterSelector" in header and "Spacer(minLength: 0)" in header and "editButton" in header
assert header.index("filterSelector") < header.index("Spacer(minLength: 0)") < header.index("editButton")
assert ".frame(maxWidth: .infinity, minHeight: ClipControlMetrics.actionTarget, alignment: .leading)" in header
assert 'Image(systemName: "chevron.down")' in header
assert "setFilterPresented(false)" in selector and "select(filter)" in selector
assert "Menu {" in selector.split("#else",1)[1]
desktop=filters.split("ForEach(desktopRows",1)[1].split("private var filterHeader",1)[0]
assert ".padding(.horizontal, LibraryLayoutMetrics.contentInset)" in desktop
assert ".padding(.horizontal, LibraryLayoutMetrics.contentInset)" in inline
assert ".frame(width: ClipControlMetrics.actionTarget, height: ClipControlMetrics.actionTarget, alignment: .trailing)" in filters
assert ".padding(.horizontal, LayoutMetrics.small)" not in mac
print("PASS: shared filter layout, matching Mac header and tag row insets, trailing tag management icon")

brand=sidebar.split('Button(action: openGuideEntry) {',1)[1].split('ExtensionStatusEntry',1)[0]
assert 'Text(verbatim: "ioant Clip")' in brand and 'chevron.right' not in brand
assert 'guideEntryIcon' in brand and 'guideEntryTitle' in brand
assert 'MacBrandLogo(side:36,displayScale:brandDisplayScale)' in sidebar
logo=(root/"App/DesignSystem/Theme/MacBrandLogo.swift").read_text()
assert 'context.interpolationQuality = .high' in logo and 'setShouldAntialias(true)' in logo
assert 'side*max(1,displayScale)' in logo and 'NSImage(cgImage:image,size:NSSize(width:side,height:side))' in logo
assert '.frame(width: 23, height: 23)' in sidebar
assert '.navigationTitle("")' in sidebar and '.navigationTitle(ClipPreferencesScope.windowTitle)' in sidebar
window=(root/"App/Platform/Window/MainWindowSizing.swift").read_text()
assert 'window.titleVisibility = .hidden' in window
assert window.index('window.titleVisibility = .hidden') < window.index('guard !ClipPreferencesScope.defaults.bool')
import struct
asset=root/"App/Resources/Brand.xcassets/ClipBrandLogo.imageset/ClipBrandLogo.png"
with asset.open("rb") as stream:
    header=stream.read(24)
assert header[:8]==b"\x89PNG\r\n\x1a\n" and struct.unpack_from(">II",header,16)==(1024,1024)
print("PASS: Mac brand row uses full-resolution asset, 36pt image and product wordmark without chevron; title text hidden independently of sizing migration")
