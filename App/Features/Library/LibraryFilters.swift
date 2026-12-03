import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct LibraryFilters: View {
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var language: LanguagePreferences
    #if os(macOS)
    @State private var filterPresented = false
    @State private var hoveredFilter: TagFilter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    let store: LocalLibraryStore
    let selection: TagFilter
    let visibleTags: [String]
    let compact: Bool
    let select: (TagFilter) -> Void
    let edit: () -> Void

    private var filters: [TagFilter] { [.all, .untagged] + store.allTags.map(TagFilter.tag) }
    private var shortcuts: [TagFilter] { visibleTags.map(TagFilter.tag) }
    private var desktopRows: [TagFilter] {
        #if os(macOS)
        // All clips is always available in the header dropdown.
        return [.untagged] + shortcuts
        #else
        return [.all, .untagged] + shortcuts
        #endif
    }

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                filterHeader
                if !shortcuts.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: LayoutMetrics.chipSpacing) {
                            ForEach(visibleTags, id: \.self) { tag in
                                let filter = TagFilter.tag(tag)
                                Button { select(filter) } label: {
                                    TagChip(tag: tag, color: store.color(for: tag), selected: isSelected(filter))
                                        .frame(maxWidth: 160)
                                        .frame(minHeight: ClipControlMetrics.actionTarget)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(isSelected(filter) ? [.isSelected] : [])
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, LibraryLayoutMetrics.contentInset)
            .padding(.vertical, LayoutMetrics.xSmall)
        } else {
            VStack(spacing: 0) {
                #if os(macOS)
                desktopFilterHeader
                #else
                filterHeader
                    .padding(.horizontal, LibraryLayoutMetrics.contentInset)
                    .padding(.vertical, LayoutMetrics.xSmall)
                #endif
                // Keep the untagged and configured shortcut rows with their counts.
                // On Mac the redundant All clips row lives only in the dropdown.
                ForEach(desktopRows, id: \.self) { filter in
                    Button { select(filter) } label: {
                        row(filter)
                            .padding(.horizontal, LibraryLayoutMetrics.contentInset)
                            .padding(.vertical, LayoutMetrics.xSmall)
                            .background(isSelected(filter) ? theme.selectedFilter : Color.clear)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected(filter) ? [.isSelected] : [])
                }
            }
        }
    }

    /// The header has identical leading/trailing roles on both platforms.
    /// A macOS native Menu re-lays out its label as a centered popup cell;
    /// use a plain SwiftUI button there so the full custom label is retained.
    private var filterHeader: some View {
        HStack(spacing: LayoutMetrics.medium) {
            filterSelector
                .layoutPriority(1)
            Spacer(minLength: 0)
            editButton
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterLabel: some View {
        HStack(spacing: LayoutMetrics.small) {
            Image(systemName: icon(selection))
                .fixedSize()
            title(selection).font(.body).lineLimit(1)
            #if os(macOS)
            Spacer(minLength: 0)
            #endif
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .medium))
                .fixedSize()
                #if os(macOS)
                .rotationEffect(.degrees(filterPresented ? 180 : 0))
                #endif
                .accessibilityHidden(true)
        }
        .foregroundStyle(theme.action)
        .frame(maxWidth: .infinity, minHeight: ClipControlMetrics.actionTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var editButton: some View {
        Button {
            #if os(macOS)
            setFilterPresented(false)
            #endif
            edit()
        } label: {
            #if os(macOS)
            Image(systemName: "tag")
                .font(.system(size: ClipControlMetrics.actionSymbol, weight: .medium))
                .foregroundStyle(theme.action)
                .frame(width: ClipControlMetrics.actionTarget, height: ClipControlMetrics.actionTarget, alignment: .trailing)
                .contentShape(Rectangle())
            #else
            Label { Text(verbatim: language.localized("tags.manage")) } icon: { Image(systemName: "tag") }
                .labelStyle(.iconOnly)
                .foregroundStyle(theme.action)
                .clipActionLabel()
            #endif
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: language.localized("tags.manage")))
        .accessibilityLabel(Text(verbatim: language.localized("tags.manage")))
        .accessibilityIdentifier("clip-edit-visible-tags")
    }

    private var filterSelector: some View {
        #if os(macOS)
        Button { setFilterPresented(!filterPresented) } label: {
            filterLabel
                .background {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(filterPresented ? theme.selectedFilter : theme.panelSurface)
                        .padding(.horizontal, -LayoutMetrics.xSmall)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: language.localized("library.filter")))
        .accessibilityValue(title(selection))
        .accessibilityIdentifier("clip-filter")
        #else
        Menu {
            ForEach(filters, id: \.self) { filter in
                Button { select(filter) } label: {
                    Label { title(filter) } icon: { menuIcon(filter) }
                }
            }
        } label: {
            filterLabel
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(Text(verbatim: language.localized("library.filter")))
        .accessibilityValue(title(selection))
        .accessibilityIdentifier("clip-filter")
        #endif
    }

    #if os(macOS)
    private func setFilterPresented(_ presented: Bool) {
        guard presented != filterPresented else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            filterPresented = presented
            if !presented { hoveredFilter = nil }
        }
    }

    // Inline disclosure rather than an NSPopover: it always opens below the
    // selector, cannot cover the brand/toolbar, and keeps the vertical rows.
    private var desktopFilterHeader: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
            filterHeader
            if filterPresented {
                desktopFilterChoices
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, LibraryLayoutMetrics.contentInset)
        .padding(.vertical, LayoutMetrics.xSmall)
        .background {
            MacFilterDismissMonitor(active: filterPresented) {
                setFilterPresented(false)
            }
        }
        .onChange(of: selection) { _, _ in setFilterPresented(false) }
        .onDisappear { filterPresented = false }
    }

    private var desktopFilterChoices: some View {
        let rowHeight = ClipControlMetrics.actionTarget
        let height = min(CGFloat(188), CGFloat(filters.count) * rowHeight + 2 * LayoutMetrics.xSmall)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(filters, id: \.self) { filter in
                    Button {
                        setFilterPresented(false)
                        select(filter)
                    } label: {
                        HStack(spacing: LayoutMetrics.small) {
                            Image(systemName: icon(filter))
                                .foregroundStyle(isSelected(filter) ? theme.action : color(filter))
                            title(filter).lineLimit(1)
                                .foregroundStyle(isSelected(filter) ? theme.action : theme.primaryText)
                            Spacer(minLength: LayoutMetrics.xSmall)
                            Text(count(filter), format: .number)
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                                .monospacedDigit()
                                .fixedSize()
                            Image(systemName: "checkmark")
                                .font(.caption)
                                .foregroundStyle(theme.action)
                                .opacity(isSelected(filter) ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, LayoutMetrics.small)
                        .frame(height: rowHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isSelected(filter) ? theme.selectedFilter :
                                    (hoveredFilter == filter ? theme.selectedRow : Color.clear),
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        if hovering { hoveredFilter = filter }
                        else if hoveredFilter == filter { hoveredFilter = nil }
                    }
                    .accessibilityAddTraits(isSelected(filter) ? [.isSelected] : [])
                }
            }
            .padding(LayoutMetrics.xSmall)
        }
        .frame(height: height)
        .background(theme.panelSurface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.divider, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityIdentifier("clip-filter-choices")
    }
    #endif

    private func isSelected(_ filter: TagFilter) -> Bool {
        if case .tag(let selected) = selection, case .tag(let name) = filter {
            return TagColor.key(selected) == TagColor.key(name)
        }
        return selection == filter
    }

    private func count(_ filter: TagFilter) -> Int {
        switch filter {
        case .all: store.totalCount
        case .untagged: store.untaggedCount
        case .tag(let name): store.tagCounts[name] ?? 0
        }
    }

    private func title(_ filter: TagFilter) -> Text {
        switch filter {
        case .all: Text(verbatim: language.localized("library.all"))
        case .untagged: Text(verbatim: language.localized("library.untagged"))
        case .tag(let name): Text(verbatim: name)
        }
    }

    private func icon(_ filter: TagFilter) -> String {
        switch filter {
        case .all: "tray.full"
        case .untagged: "tag.slash"
        case .tag: "tag.fill"
        }
    }

    private func color(_ filter: TagFilter) -> Color {
        if case .tag(let name) = filter { return store.color(for: name).swiftUIColor }
        return theme.secondaryText
    }

    private func menuIcon(_ filter: TagFilter) -> Image {
        let symbol = isSelected(filter) ? "checkmark" : icon(filter)
        #if os(iOS)
        if let image = UIImage(systemName: symbol) {
            let tint = isSelected(filter) ? theme.action : color(filter)
            return Image(uiImage: image.withTintColor(UIColor(tint), renderingMode: .alwaysOriginal))
        }
        #endif
        return Image(systemName: symbol)
    }

    private func row(_ filter: TagFilter) -> some View {
        HStack(spacing: LayoutMetrics.small) {
            if case .tag(let name) = filter {
                TagChip(tag: name, color: store.color(for: name), selected: isSelected(filter))
            } else {
                Image(systemName: icon(filter)).foregroundStyle(isSelected(filter) ? theme.action : color(filter))
                title(filter).lineLimit(1)
                    .foregroundStyle(isSelected(filter) ? theme.action : theme.primaryText)
            }
            Spacer(minLength: LayoutMetrics.xSmall)
            Text(count(filter), format: .number)
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .fixedSize()
            if isSelected(filter) {
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(theme.action)
            }
        }
        .frame(maxWidth: .infinity, minHeight: ClipControlMetrics.actionTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}

#if os(macOS)
/// Listen only while the inline panel is open. Outside clicks are passed
/// through untouched; Escape is consumed only for this window's open panel.
private struct MacFilterDismissMonitor: NSViewRepresentable {
    let active: Bool
    let dismiss: () -> Void

    final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Coordinator {
        var monitor: Any?
        var dismiss: (() -> Void)?

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            dismiss = nil
        }

        func update(active: Bool, anchor: AnchorView, dismiss: @escaping () -> Void) {
            guard active else { stop(); return }
            self.dismiss = dismiss
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self, weak anchor] event in
                guard let self, let anchor, let window = anchor.window else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53 && event.window === window {
                        self.dismiss?()
                        return nil
                    }
                    return event
                }
                if event.window !== window || !anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                    self.dismiss?()
                }
                return event
            }
        }

        deinit { stop() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AnchorView { AnchorView(frame: .zero) }
    func updateNSView(_ nsView: AnchorView, context: Context) {
        context.coordinator.update(active: active, anchor: nsView, dismiss: dismiss)
    }
    static func dismantleNSView(_ nsView: AnchorView, coordinator: Coordinator) {
        coordinator.stop()
    }
}
#endif
