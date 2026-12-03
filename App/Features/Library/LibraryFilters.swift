import SwiftUI
#if os(iOS)
import UIKit
#endif

struct LibraryFilters: View {
    @Environment(\.clipTheme) private var theme
    #if os(macOS)
    @State private var filterPresented = false
    #endif
    let store: LocalLibraryStore
    let selection: TagFilter
    let visibleTags: [String]
    let compact: Bool
    let select: (TagFilter) -> Void
    let edit: () -> Void

    private var filters: [TagFilter] { [.all, .untagged] + store.allTags.map(TagFilter.tag) }
    private var shortcuts: [TagFilter] { visibleTags.map(TagFilter.tag) }
    private var desktopRows: [TagFilter] { [.all, .untagged] + shortcuts }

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
                filterHeader
                    .padding(.horizontal, LibraryLayoutMetrics.contentInset)
                    .padding(.vertical, LayoutMetrics.xSmall)
                // Preserve the desktop vertical rows, counts, selected state
                // and visibility shortcuts. Only the selector header changes.
                ForEach(desktopRows, id: \.self) { filter in
                    Button { select(filter) } label: {
                        row(filter)
                            .padding(.horizontal, LayoutMetrics.medium)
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
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .medium))
                .fixedSize()
                .accessibilityHidden(true)
        }
        .foregroundStyle(theme.action)
        .frame(maxWidth: .infinity, minHeight: ClipControlMetrics.actionTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var editButton: some View {
        Button(action: edit) {
            Label("tags.manage", systemImage: "tag").labelStyle(.iconOnly)
                .foregroundStyle(theme.action)
                .clipActionLabel()
        }
        .buttonStyle(.plain)
        .help(Text("tags.manage"))
        .accessibilityIdentifier("clip-edit-visible-tags")
    }

    private var filterSelector: some View {
        #if os(macOS)
        Button { filterPresented.toggle() } label: {
            filterLabel
        }
        .buttonStyle(.plain)
        .popover(isPresented: $filterPresented, arrowEdge: .top) {
            desktopFilterChoices
        }
        .accessibilityLabel(Text("library.filter"))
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
        .accessibilityLabel(Text("library.filter"))
        .accessibilityValue(title(selection))
        .accessibilityIdentifier("clip-filter")
        #endif
    }

    #if os(macOS)
    private var desktopFilterChoices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
                ForEach(filters, id: \.self) { filter in
                    Button {
                        filterPresented = false
                        select(filter)
                    } label: {
                        HStack(spacing: LayoutMetrics.small) {
                            Image(systemName: icon(filter))
                                .foregroundStyle(isSelected(filter) ? theme.action : color(filter))
                            title(filter).lineLimit(1)
                                .foregroundStyle(theme.primaryText)
                            Spacer(minLength: 0)
                            if isSelected(filter) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(theme.action)
                            }
                        }
                        .padding(.horizontal, LayoutMetrics.small)
                        .frame(minHeight: ClipControlMetrics.actionTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected(filter) ? [.isSelected] : [])
                }
            }
            .padding(LayoutMetrics.small)
        }
        .frame(width: 224, height: min(320, CGFloat(filters.count) * (ClipControlMetrics.actionTarget + LayoutMetrics.xSmall) + LayoutMetrics.small * 2))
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
        case .all: Text("library.all")
        case .untagged: Text("library.untagged")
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
            if isSelected(filter) {
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(theme.action)
            }
        }
        .frame(maxWidth: .infinity, minHeight: ClipControlMetrics.actionTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}
