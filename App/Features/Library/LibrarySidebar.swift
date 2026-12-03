import SwiftUI

struct LibrarySidebar: View {
    @EnvironmentObject var store: LocalLibraryStore
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var language: LanguagePreferences
    @EnvironmentObject private var updates: UpdateController
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.displayScale) private var brandDisplayScale
    #endif
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Binding var selected: UUID?
    @Binding var compactColumn: NavigationSplitViewColumn
    @Binding var checked: Set<UUID>
    @Binding var selecting: Bool
    @Binding var query: String
    @Binding var appSettings: Bool
    @Binding var updateDetails: Bool
    @Binding var storageSettings: Bool
    @Binding var usageGuide: Bool
    let guideViewed: Bool
    @Binding var extensionDetails: Bool
    let requestConfirmation: (LibraryView.Confirmation) -> Void
    let requestCloud: (LocalLibraryStore.CloudClipAction?,Set<UUID>) -> Void
    @Binding var tagFilter: TagFilter
    let visibleTags: [String]
    let editVisibleTags: () -> Void
    let addCapture: () -> Void
    let upgradeForLimit: () -> Void
    let screenshot: ((ScreenScreenshot.Mode) -> Void)?
    let screenshotBusy: Bool
    private var compact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }
    @State private var rows: [ClipLocalRepository.Row] = []
    @State private var total = 0
    @State private var cloudStates: [UUID:ClipCloudLocalState] = [:]
    @State private var loadedRequest: PageRequest?
    @State private var moreTask: Task<Void, Never>?
    private struct PageRequest: Equatable {
        let revision: Int
        let query: String
        let tagFilter: TagFilter
    }
    private var request: PageRequest {
        PageRequest(revision: store.listRevision, query: query, tagFilter: tagFilter)
    }
    private func reload(_ key: PageRequest) async {
        cancelPagination()
        do {
            if key.query != loadedRequest?.query && !key.query.isEmpty {
                try await Task.sleep(for: .milliseconds(160))
            }
            let page = try await store.loadPage(query: key.query, filter: key.tagFilter, after: nil)
            guard !Task.isCancelled, request == key else { return }
            total = page.total ?? page.rows.count
            rows = page.rows
            loadedRequest = key
            cloudStates = [:]
            await updateCloudStates(page.rows,key:key)
        } catch {
            guard !Task.isCancelled, request == key else { return }
            store.error = LibraryIssue(error)
            rows = []
            total = 0
            loadedRequest = key
        }
    }

    private func updateCloudStates(_ page: [ClipLocalRepository.Row], key: PageRequest) async {
        guard let account = store.activeCloudAccount, store.cloudAvailable else { return }
        guard let states = try? await store.loadCloudStates(page.map(\.id),account:account),
              !Task.isCancelled, request == key, store.activeCloudAccount == account else { return }
        cloudStates.merge(states) { _,new in new }
    }

    private func cancelPagination() {
        moreTask?.cancel()
        moreTask = nil
    }

    private func loadMore(after id: UUID) {
        let key = request
        guard moreTask == nil, loadedRequest == key, rows.count < total,
              let cursor = rows.last, cursor.id == id else { return }
        moreTask = Task {
            defer { if !Task.isCancelled { moreTask = nil } }
            do {
                let page = try await store.loadPage(query: key.query, filter: key.tagFilter, after: cursor)
                guard !Task.isCancelled, request == key, rows.last?.id == cursor.id else { return }
                if page.rows.isEmpty { total = rows.count }
                else {
                    rows += page.rows
                    await updateCloudStates(page.rows,key:key)
                }
            } catch {
                guard !Task.isCancelled, request == key else { return }
                store.error = LibraryIssue(error)
            }
        }
    }
    // Use zero native row insets so the custom separator spans the entire
    // row. ClipListRow owns content padding independently of the separator.
    private let clipRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

    private var guideEntryTitle: String {
        language.localized(guideViewed ? "settings.title" : "settings.guide.title")
    }

    @ViewBuilder private var guideEntryIcon: some View {
        if guideViewed {
            #if os(macOS)
            MacBrandLogo(side:36,displayScale:brandDisplayScale)
            #else
            Image("ClipBrandLogo")
                .renderingMode(.original).resizable().scaledToFit()
                .frame(width: 23, height: 23)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            #endif
        } else {
            Image(systemName: "lightbulb")
                .font(.system(size: ClipControlMetrics.actionSymbol, weight: .regular))
                .foregroundStyle(theme.action)
        }
    }

    private func openGuideEntry() {
        if guideViewed { appSettings = true }
        else { usageGuide = true }
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            Button(action: openGuideEntry) {
                HStack(spacing: LayoutMetrics.medium) {
                    guideEntryIcon
                    if guideViewed {
                        Text(verbatim: "ioant Clip")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(theme.primaryText)
                    } else {
                        Text(verbatim: guideEntryTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.action)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, LibraryLayoutMetrics.contentInset)
                .padding(.vertical, LayoutMetrics.small)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: guideEntryTitle))
            .accessibilityIdentifier(guideViewed ? "clip-brand-settings" : "clip-usage-guide")
            ExtensionStatusEntry(showingDetails: $extensionDetails)
            ClipThemeDivider()
            #endif
            if store.captureWaitingForSpace {
                Button(action: upgradeForLimit) {
                    VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
                        Text(verbatim: language.localized("settings.purchase.upgrade"))
                        Text(verbatim: language.localized("settings.purchase.captureWaiting"))
                            .font(.caption).foregroundStyle(ClipProPalette.mutedInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(ClipProButtonStyle()).padding(LayoutMetrics.small)
            }
            if let issue = store.captureInboxIssue {
                Label { Text(verbatim: language.localized(issue)) }
                      icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(LayoutMetrics.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("clip-inbox-warning")
            }
            if let issue = store.cloudIssue, store.cloudBatchSummary == nil {
                Button { storageSettings = true } label: {
                    Label { Text(verbatim: language.localized(issue)) }
                          icon: { Image(systemName: "exclamationmark.icloud") }
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain).padding(LayoutMetrics.small)
            }
            LibraryFilters(store: store, selection: tagFilter, visibleTags: visibleTags, compact: compact,
                           select: applyFilter, edit: editVisibleTags)
            ClipThemeDivider()
            collectionHeader
            List {
                if rows.isEmpty && loadedRequest != request {
                    ProgressView().controlSize(.small)
                        .listRowBackground(Color.clear)
                } else if rows.isEmpty {
                    Label(query.isEmpty ? LocalizedStringKey("library.noClips") : LocalizedStringKey("library.noResults"), systemImage: query.isEmpty ? "tray" : "magnifyingglass")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.vertical, LayoutMetrics.small)
                        .padding(.horizontal, LibraryLayoutMetrics.contentInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(clipRowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(rows) { note in
                    Button { open(note) } label: {
                        ClipListRow(note: note, selecting: selecting, checked: checked.contains(note.id), color: store.color(for:), cloudState:store.activeCloudAccount == nil ? nil : cloudStates[note.id],
                                    cloudActivity:store.cloudActivity?.clipID == note.id ? store.cloudActivity?.stage : nil)
                            .overlay(alignment: .leading) {
                                if (selecting ? checked.contains(note.id) : selected == note.id) {
                                    Rectangle().fill(theme.action).frame(width: 2)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        // Always available, including Free and disconnected users.
                        cloudActions(id:note.id,state:store.activeCloudAccount == nil ? nil : cloudStates[note.id])
                    }
                    .draggable(ClipDragReference(id: note.id))
                    .listRowInsets(clipRowInsets)
                    .listRowSeparator(.hidden)
                    .listRowBackground((selecting ? checked.contains(note.id) : selected == note.id) ? theme.selectedRow : Color.clear)
                    .accessibilityAddTraits((selecting ? checked.contains(note.id) : selected == note.id) ? [.isSelected] : [])
                    .onAppear { loadMore(after: note.id) }
                }
            }
            .listStyle(.plain)
            // Keep the tinted sidebar visible even in the empty scroll area.
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 0, for: .scrollContent)
            #if os(iOS)
            .contentMargins(.horizontal, 0, for: .scrollContent)
            #endif
            .accessibilityIdentifier("clip-list")
            #if os(macOS)
            if updates.showReminder, let release = updates.release {
                ClipThemeDivider()
                Button { updateDetails = true } label: {
                    HStack(spacing: LayoutMetrics.small) {
                        Image(systemName: "arrow.up.circle").foregroundStyle(theme.action)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: language.localized("settings.update.available")).font(.subheadline.weight(.medium))
                            Text(verbatim: release.version).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(LayoutMetrics.medium).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("clip-update-reminder")
            }
            #endif
        }
        .background(theme.sidebarSurface)
        .task(id: request) { [key = request] in await reload(key) }
        .onDisappear { cancelPagination() }
        #if os(macOS)
        // The sidebar owns the visible brand; the main titlebar need not repeat it.
        .navigationTitle("")
        #else
        .navigationTitle(ClipPreferencesScope.windowTitle)
        #endif
        .searchable(text: $query, prompt: Text("library.search"))
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openGuideEntry) {
                    guideEntryIcon
                }
                .accessibilityIdentifier(guideViewed ? "clip-brand-settings" : "clip-usage-guide")
                .accessibilityLabel(Text(verbatim: guideEntryTitle))
            }
            #endif
            #if os(macOS)
            ToolbarItem {
                HStack(spacing: LayoutMetrics.medium) {
                    libraryToolbarActions
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(theme.action)
                .tint(theme.action)
                .padding(.horizontal, LayoutMetrics.medium)
                .padding(.vertical, LayoutMetrics.small)
                .background(theme.panelSurface, in: Capsule())
                .overlay { Capsule().strokeBorder(theme.divider, lineWidth: 1) }
            }
            #else
            ToolbarItemGroup { libraryToolbarActions }
            #endif
        }
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 420)
        #endif
    }

    @ViewBuilder private var libraryToolbarActions: some View {
                #if os(iOS)
                ExtensionStatusEntry(showingDetails: $extensionDetails)
                #endif
                #if os(macOS)
                if let screenshot {
                    Menu {
                        ScreenshotMenuItems(action: screenshot, settings: { openWindow(id: "clip-screenshot-settings") })
                    } label: {
                        Label("library.screenshot", systemImage: "camera.viewfinder")
                            .foregroundStyle(theme.action)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("library.screenshot")
                    .accessibilityIdentifier("clip-screenshot")
                }
                #endif
                CloudStorageToolbarButton { storageSettings = true }
                Button { appSettings = true } label: {
                    Label { Text(verbatim: language.localized("settings.title")) } icon: {
                        Image(systemName: "gearshape")
                            .overlay(alignment: .topTrailing) {
                                #if os(iOS)
                                if updates.showReminder {
                                    Circle().fill(theme.action).frame(width: 7, height: 7).offset(x: 4, y: -3)
                                }
                                #endif
                            }
                    }.foregroundStyle(theme.action)
                }
                    .accessibilityIdentifier("clip-settings")
    }

    @ViewBuilder private func cloudActions(id: UUID, state: ClipCloudLocalState?) -> some View {
        Button {
            requestCloud(.publish,[id])
        } label: {
            Label("sync.clipAction",systemImage:"icloud")
        }
        .disabled(store.cloudBusy)
        if let state {
            switch state {
            case .synchronized,.localChanges:
                Button { requestCloud(.withdraw,[id]) } label: {
                    Label("sync.v2.withdrawClip",systemImage:"icloud.slash")
                }.disabled(store.cloudBusy)
            case .pending,.stalePending,.reconciliationRequired:
                Button("sync.v2.queue") { storageSettings = true }
            default: EmptyView()
            }
        }
    }

    private var collectionHeader: some View {
        HStack(spacing: LayoutMetrics.xSmall) {
            if selecting {
                Text("library.selected \(checked.count)")
            } else {
                if let limit = store.localClipLimit {
                    Text(verbatim: "\(language.localized("settings.purchase.localClips")) · \(store.totalCount)/\(limit)")
                } else {
                    Text("library.count \(total)")
                }
            }
            Spacer(minLength: 0)
            if store.libraryWriteBusy {
                ProgressView().controlSize(.small)
            } else if selecting {
                Menu {
                    Button("sync.v2.publishClip") { requestCloud(.publish,checked) }
                    if store.activeCloudAccount != nil {
                        Button("sync.v2.withdrawClip") { requestCloud(.withdraw,checked) }
                    }
                } label: { Image(systemName:"icloud").clipActionLabel() }
                .disabled(store.cloudBusy || checked.isEmpty || checked.count > 40)
                .accessibilityLabel(Text("sync.icloud"))
                LibrarySelectionBar(count: checked.count, merge: {
                    requestConfirmation(.merge(checked))
                }, delete: {
                    requestConfirmation(.delete(checked))
                }, done: toggleSelection)
            } else {
                Button(action: addCapture) {
                    Label { Text(verbatim: language.localized("common.add")) } icon: { Image(systemName: "plus") }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(theme.action)
                        .clipActionLabel()
                }
                .buttonStyle(.borderless)
                .help(Text(verbatim: language.localized("common.add")))
                .accessibilityIdentifier("clip-add-capture")
                Button(action: toggleSelection) {
                    Label("common.edit", systemImage: "square.and.pencil")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(theme.action)
                        .clipActionLabel()
                }
                .buttonStyle(.borderless)
                .help(Text("common.edit"))
                .accessibilityIdentifier("clip-select")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, LibraryLayoutMetrics.contentInset)
        .padding(.vertical, LayoutMetrics.xSmall)
    }

    private func toggleSelection() {
        selecting.toggle()
        checked.removeAll()
    }

    private func open(_ note: ClipLocalRepository.Row) {
        if selecting {
            guard !store.libraryWriteBusy else { return }
            if checked.contains(note.id) { checked.remove(note.id) } else { checked.insert(note.id) }
        } else {
            selected = note.id
            compactColumn = .detail
        }
    }
    private func applyFilter(_ filter: TagFilter) {
        tagFilter = filter
        checked.removeAll()
        guard filter != .all, let id = selected else { return }
        Task {
            do {
                let matches = try await store.matchesFilter(filter, note: id)
                guard !matches, selected == id, tagFilter == filter else { return }
                selected = nil
            } catch {
                guard !Task.isCancelled, selected == id, tagFilter == filter else { return }
                store.error = LibraryIssue(error)
            }
        }
    }
}
