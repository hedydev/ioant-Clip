import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.clipTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    @ObservedObject private var screenCapture = ScreenCaptureController.shared
    #endif
    @State private var selected: UUID?
    @State private var loaded: (id: UUID, note: Note?)?
    @State private var copiedID: UUID?
    @AppStorage("ioant.clip.library.plainPreview.v1") private var plainPreview = false
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var checked = Set<UUID>()
    @State private var selecting = false
    @AppStorage("ioant.clip.library.search.v1") private var query = ""
    @State private var importing = false
    @State private var savingCapture = false
    @State private var usageGuide = false
    @State private var extensionDetails = false
    @State private var appSettings = false
    @State private var storageSettings = false
    @State private var editingVisibleTags = false
    @State private var draftVisibleTags = Set<String>()
    @AppStorage("ioant.clip.library.visibleTags.v1") private var savedVisibleTags = ""
    @State private var sheetParentSize = PresentationMetrics.mainDefault
    @State private var editing: Note?
    @State private var confirmation: Confirmation?
    @AppStorage("ioant.clip.library.filter.v1") private var savedFilter = "all"
    private var tagFilter: TagFilter {
        get { TagFilter(preference: savedFilter) }
        nonmutating set { savedFilter = newValue.preference }
    }
    private var filterBinding: Binding<TagFilter> {
        Binding(get: { tagFilter }, set: { tagFilter = $0 })
    }
    enum Confirmation {
        case delete(Set<UUID>)
        case merge(Set<UUID>)
        case cloud(LocalLibraryStore.CloudConfirmation)

        static func cloudTitle(_ action: LocalLibraryStore.CloudClipAction) -> String {
            switch action {
            case .publish: "sync.v2.publishClip"
            case .withdraw: "sync.v2.withdrawClip"
            }
        }

        var title: Text {
            switch self {
            case .delete(let ids): Text("library.delete.confirm \(ids.count)")
            case .merge(let ids): Text("library.merge.confirm \(ids.count)")
            case .cloud(let exact): Text(LocalizedStringKey(Self.cloudTitle(exact.action)))
            }
        }
    }

    private var presentingConfirmation: Binding<Bool> {
        Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })
    }

    private struct DetailRequest: Equatable {
        let id: UUID?
        let revision: Int
    }

    private var detailRequest: DetailRequest {
        DetailRequest(id: selected, revision: store.listRevision)
    }

    var current: Note? { loaded?.id == selected ? loaded?.note : nil }
    var tags: [String] { store.allTags }
    private var visibleTags: [String] { VisibleLibraryTags.resolve(savedVisibleTags, available: tags) }
    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            LibrarySidebar(selected: $selected, compactColumn: $compactColumn, checked: $checked, selecting: $selecting, query: $query, appSettings: $appSettings, storageSettings: $storageSettings, usageGuide: $usageGuide, extensionDetails: $extensionDetails, requestConfirmation: { confirmation = $0 }, tagFilter: filterBinding, visibleTags: visibleTags, editVisibleTags: {
                draftVisibleTags = Set(visibleTags.map(TagColor.key))
                editingVisibleTags = true
            }, addCapture: showCaptureActions, screenshot: screenshotAction, screenshotBusy: screenshotBusy)
        } detail: {
            ClipDetailView(current: current, loadingNote: selected != nil && loaded?.id != selected, sheetParentSize: sheetParentSize, tags: tags, plainPreview: $plainPreview, copiedID: $copiedID, editing: $editing, requestDelete: { confirmation = .delete([$0]) }, importing: $importing, paste: paste)
                #if os(macOS)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(theme.columnSeparator(for: colorScheme))
                        .frame(width: 1 / max(displayScale, 1))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                #endif
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let summary = store.cloudBatchSummary {
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text("sync.v2.batchCompleted \(summary.completed)")
                        Text("sync.v2.batchSkipped \(summary.skipped)")
                        Text("sync.v2.batchUnconfirmed \(summary.unconfirmed)")
                        Text("sync.v2.batchNotProcessed \(summary.notProcessed)")
                    }.font(.caption)
                    Spacer()
                    Button { store.clearCloudBatchSummary() } label: { Image(systemName:"xmark.circle") }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("common.ok"))
                }.padding(LayoutMetrics.small)
            }
            if let issue = store.cloudIssue { Text(LocalizedStringKey(issue)).font(.callout).foregroundStyle(.secondary).padding(LayoutMetrics.small) }
            if let issue = store.captureInboxIssue {
                HStack(alignment: .top, spacing: LayoutMetrics.small) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(verbatim: language.localized(issue))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(LayoutMetrics.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial)
                .accessibilityIdentifier("clip-inbox-warning")
            }
        }
        .background { GeometryReader { geometry in
            Color.clear.preference(key: SheetParentSizeKey.self, value: geometry.size)
        } }
        .onPreferenceChange(SheetParentSizeKey.self) { size in
            if size.width > 0 && size.height > 0 { sheetParentSize = size }
        }
        .task(id: detailRequest) { [request = detailRequest] in
            guard let id = request.id else {
                if !Task.isCancelled { loaded = nil }
                return
            }
            do {
                let note = try await store.loadNote(id)
                guard !Task.isCancelled, request == detailRequest else { return }
                if loaded?.id != id || loaded?.note != note { loaded = (id, note) }
            } catch {
                guard !Task.isCancelled, request == detailRequest else { return }
                loaded = (id, nil)
                store.error = LibraryIssue(error)
            }
        }
        .onChange(of: selected) { _, _ in copiedID = nil }
        .onChange(of: store.lastIncoming) { _, id in
            if let id, !selecting { selected = id; compactColumn = .detail; tagFilter = .all; query = "" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                guard !savingCapture else { return }
                savingCapture = true
                Task {
                    defer { savingCapture = false }
                    if let id = await store.importFile(url) { showSavedCapture(id) }
                }
            case .failure(let error): store.error = LibraryIssue(error)
            }
        }
        .sheet(isPresented: $extensionDetails) {
            ClipSheet(title: "settings.extensions", size: .large, parentSize: sheetParentSize) {
                ModalScrollPage { ExtensionSettingsSection() }
            }
        }
        .sheet(isPresented: $usageGuide) {
            ClipSheet(title: "settings.guide.title", size: .large, parentSize: sheetParentSize) {
                UsageGuideView()
            }
        }
        .sheet(isPresented: $appSettings) {
            ClipSheet(title: "settings.title", size: .large, parentSize: sheetParentSize) {
                AppSettingsView()
            }
        }
        .sheet(isPresented: $storageSettings) {
            ClipSheet(title: "sync.title", size: .large, parentSize: sheetParentSize) {
                SyncSettingsView()
            }
        }
        .sheet(isPresented: $editingVisibleTags) {
            ClipSheet(title: "tags.display", parentSize: sheetParentSize, showsCancel: true, onConfirm: {
                savedVisibleTags = VisibleLibraryTags.preference(for: draftVisibleTags.intersection(tags.map(TagColor.key)))
                return true
            }) {
                LibraryVisibleTagsEditor(selected: $draftVisibleTags)
            }
        }
        .sheet(item: $editing) { note in
            EditClipView(note: note, store: store, parentSize: sheetParentSize) { title, tags, colors, marker in
                return await store.editClip(note.id, title: title, tags: tags, colors: colors, marker: marker, expected: .init(note))
            }
        }
        .onChange(of: tags, initial: true) { _, available in
            if editingVisibleTags { draftVisibleTags.formIntersection(available.map(TagColor.key)) }
            if case .tag(let tag) = tagFilter, !available.contains(where: { TagColor.key($0) == TagColor.key(tag) }) { tagFilter = .all }
        }
        .confirmationDialog(confirmation?.title ?? Text(""), isPresented: presentingConfirmation,
                            titleVisibility: .visible, presenting: confirmation) { action in
            switch action {
            case .delete(let ids):
                Button("common.delete", role: .destructive) { Task { await delete(ids) } }.disabled(store.libraryWriteBusy)
            case .merge(let ids):
                Button("library.merge") { Task { await merge(ids) } }.disabled(store.libraryWriteBusy)
            case .cloud(let exact):
                Button(LocalizedStringKey(Confirmation.cloudTitle(exact.action))) {
                    Task { await store.performCloudClipAction(exact) }
                }.disabled(store.cloudBusy)
            }
            Button("common.cancel", role: .cancel) { confirmation = nil }
        } message: { action in
            if case .merge = action { Text("library.merge.createsNew") }
            if case .delete = action { Text("sync.v2.localDeleteConsent") }
            if case .cloud(let exact) = action { Text(LocalizedStringKey(exact.restores ? "sync.v2.restoreConsent" : "sync.v2.clipActionConsent")) }
        }
        .alert("ioant-Clip", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("common.ok") { store.error = nil } } message: { if let issue = store.error { Text(LocalizedStringKey(issue.key)); if let detail = issue.detail { Text(verbatim: detail) } } }
    }
    private func delete(_ ids: Set<UUID>) async {
        guard await store.deleteClips(ids) else { return }
        if let selected, ids.contains(selected) {
            self.selected = nil
            compactColumn = .sidebar
        }
        checked.subtract(ids)
    }

    private func merge(_ ids: Set<UUID>) async {
        let previousSelection = selected
        guard let id = await store.mergeClips(ids) else { return }
        // Do not steal focus if a new capture selected another note.
        if selected == previousSelection {
            selected = id
            compactColumn = .detail
        }
        selecting = false
        checked.subtract(ids)
    }

    private var screenshotAction: ((ScreenScreenshot.Mode) -> Void)? {
        #if os(macOS)
        captureScreenshot
        #else
        nil
        #endif
    }

    private var screenshotBusy: Bool {
        #if os(macOS)
        screenCapture.isBusy
        #else
        false
        #endif
    }

    #if os(macOS)
    private func captureScreenshot(mode: ScreenScreenshot.Mode) {
        screenCapture.capture(mode: mode, store: store, language: language)
    }
    #endif

    private func showCaptureActions() {
        guard !selecting, !savingCapture, !store.libraryWriteBusy else { return }
        selected = nil
        compactColumn = .detail
    }

    private func showSavedCapture(_ id: UUID) {
        selected = id; compactColumn = .detail; tagFilter = .all; query = ""
    }

    func paste() {
        guard !savingCapture, !store.libraryWriteBusy else { return }
        guard let part = Clipboard.read(), !part.isEmpty else { store.error = LibraryIssue("error.clipboard.empty"); return }
        savingCapture = true
        Task {
            defer { savingCapture = false }
            if let id = await store.addClipAsync(part, waitForSlot: true) { showSavedCapture(id) }
        }
    }
}

