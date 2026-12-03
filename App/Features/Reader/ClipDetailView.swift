import SwiftUI

struct ClipDetailView: View {
    @EnvironmentObject var store: LocalLibraryStore
    @Environment(\.clipTheme) private var theme
    let current: Note?
    let loadingNote: Bool
    let sheetParentSize: CGSize
    let tags: [String]
    @Binding var plainPreview: Bool
    @Binding var copiedID: UUID?
    @Binding var editing: Note?
    let requestDelete: (UUID) -> Void
    let requestCloud: (UUID) -> Void
    @Binding var importing: Bool
    let paste: () -> Void
    @State private var pendingSourceLink: URL?
    @State private var tab: ReaderTab = .original
    @State private var scrollOffset: CGFloat = 0

    private func reportScroll(_ offset: CGFloat) {
        #if os(iOS)
        let bounded = min(160,max(0,offset))
        if abs(scrollOffset-bounded) >= 1 || bounded == 0 || bounded == 160 {
            if scrollOffset != bounded { scrollOffset = bounded }
        }
        #endif
    }

    @ViewBuilder private func readerActions(_ note: Note) -> some View {
        Button { requestCloud(note.id) } label: {
            Label("sync.icloud", systemImage: "icloud").foregroundStyle(theme.action)
        }
        .disabled(store.cloudBusy)
        .accessibilityIdentifier("clip-reader-cloud")
        Button { editing = note } label: {
            Label("reader.edit", systemImage: "tag").foregroundStyle(theme.action)
        }.disabled(store.libraryWriteBusy)
        ClipExportMenu(note: note)
            .foregroundStyle(theme.action).tint(theme.action)
        Button(role: .destructive) { requestDelete(note.id) } label: {
            Label("common.delete", systemImage: "trash").foregroundStyle(theme.action)
        }.disabled(store.libraryWriteBusy)
    }

    private enum ReaderTab: Hashable { case original, media, links }

    private var mode: ClipReaderContent.Mode {
        switch tab {
        case .original: plainPreview ? .plain : .original
        case .media: .media
        case .links: .links
        }
    }

    var body: some View {
        Group {
            if let note = current {
                VStack(alignment: .leading, spacing: 0) {
                    ReaderCollapsingHeader(progress: scrollOffset / 160) {
                    VStack(alignment: .leading, spacing: 6) {
                        ClipReaderHeader(note: note)
                        if !note.tags.isEmpty { TagChipRow(tags: note.tags, color: store.color(for:)) }
                        RecommendedTagRow(note: note, existingTags: tags)
                            .id(note.id)
                        if let source = note.parts.first?.sourceURL {
                            HStack(spacing: LayoutMetrics.small) {
                                Text(verbatim: source)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                                   url.host != nil, url.user == nil, url.password == nil {
                                    Button { pendingSourceLink = url } label: {
                                        Label("reader.links.open", systemImage: "arrow.up.right")
                                            .labelStyle(.iconOnly).font(.caption)
                                            .foregroundStyle(theme.action)
                                            .frame(minWidth: ClipControlMetrics.actionTarget, minHeight: ClipControlMetrics.actionTarget)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).fixedSize()
                                    .accessibilityIdentifier("clip-source-open")
                                }
                            }
                        }
                    }.padding(LayoutMetrics.large)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.chromeSurface)
                    }
                    Picker("reader.original", selection: $tab) {
                        Text("reader.original").tag(ReaderTab.original)
                        Text("reader.media").tag(ReaderTab.media)
                        Text("reader.links").tag(ReaderTab.links)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, LayoutMetrics.large)
                    .padding(.vertical, LayoutMetrics.small)
                    .background(theme.chromeSurface)
                    ClipReaderContent(note: note, mode: mode,
                                      sheetParentSize: sheetParentSize)
                        .id(note.id)
                        .environment(\.readerScrollHandler, reportScroll)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        #if os(macOS)
                        .padding(LayoutMetrics.small)
                        #endif
                }.toolbar {
                    #if os(macOS)
                    ToolbarItem {
                        HStack(spacing: LayoutMetrics.medium) {
                            readerActions(note)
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
                    ToolbarItemGroup { readerActions(note) }
                    #endif
                }
            } else if loadingNote {
                ReaderLoadingView()
            } else {
                VStack(spacing: LayoutMetrics.large) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text("library.empty.title").font(.title2.weight(.medium))
                    Text("library.empty.description")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(action: paste) {
                        Label("library.paste", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.libraryWriteBusy)
                    Button("library.import") { importing = true }
                        .buttonStyle(.bordered)
                        .disabled(store.libraryWriteBusy)
                }
                .padding(LayoutMetrics.xLarge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.readerSurface)
        .clipLinkConfirmation($pendingSourceLink)
        .onChange(of: current?.id) { _, _ in scrollOffset = 0 }
        .onChange(of: mode) { _, _ in scrollOffset = 0 }
    }
}

private struct ClipReaderContent: View {
    enum Mode: Hashable, Sendable { case original, plain, media, links }

    private enum Prepared: Sendable {
        case html(String)
        case blocks([String], retainWhenInactive: Bool)
        case plain(String)
        case media([ClipMediaSection])
        case links([NoteLink])
    }

    private struct Request: Equatable {
        let parts: [NotePart]
        let mode: Mode
    }

    @Environment(\.readerScrollHandler) private var readerScroll
    let note: Note
    let mode: Mode
    let sheetParentSize: CGSize
    @StateObject private var thumbnails = MediaThumbnailStore(assetRoot: LibraryLocation.v2Root.appendingPathComponent("assets", isDirectory: true))
    @State private var preparedParts: [NotePart]?
    @State private var cache: [Mode: Prepared] = [:]
    @State private var contentGeneration = UUID()

    private var request: Request { Request(parts: note.parts, mode: mode) }

    /// Keep only the selected note's single, bounded original document
    /// mounted across tabs. Multi-part or large documents still release
    /// their WebViews when inactive. Never display an old content revision.
    private var retainedOriginal: [String]? {
        guard preparedParts == note.parts,
              case .blocks(let documents, true)? = cache[.original] else { return nil }
        return documents
    }

    var body: some View {
        ZStack {
            if let documents = retainedOriginal {
                ClipOriginalBlocks(note: note, documents: documents, parentSize: sheetParentSize, thumbnails: thumbnails)
                    .id(contentGeneration)
                    .opacity(mode == .original ? 1 : 0)
                    .allowsHitTesting(mode == .original)
                    .accessibilityHidden(mode != .original)
                    // The retained WebView must not drive the current tab's header.
                    .environment(\.readerScrollHandler, mode == .original ? readerScroll : nil)
            }
            if mode != .original || retainedOriginal == nil {
                activeContent
            }
        }
        .task(id: request) { [request, note] in
            if preparedParts != request.parts {
                preparedParts = request.parts
                cache.removeAll()
                contentGeneration = UUID()
                thumbnails.invalidate()
            }
            guard !Task.isCancelled, cache[request.mode] == nil else { return }
            let mode = request.mode
            let worker = Task.detached(priority: .userInitiated) { () -> Prepared? in
                guard !Task.isCancelled else { return nil }
                let result: Prepared
                switch mode {
                case .original:
                    ReaderPerformance.mark("prepare_start")
                    var documents: [String] = []
                    for part in note.parts {
                        guard !Task.isCancelled else { return nil }
                        documents.append(Note.document(for:part))
                    }
                    ReaderPerformance.mark("prepare_finish")
                    result = .blocks(documents,retainWhenInactive:documents.count == 1 &&
                                     (documents.first?.utf8.count ?? 0) <= 16 * 1024 * 1024)
                case .media: result = .media(ClipMediaSection.group(note.media))
                case .links: result = .links(note.links)
                case .plain: result = Self.preparePlainText(for:note)
                }
                return Task.isCancelled ? nil : result
            }
            // A detached task does not inherit cancellation from SwiftUI.
            // Stop superseded work and never cache a partial result.
            let content = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, preparedParts == request.parts, let content else { return }
            cache[mode] = content
        }
    }
    @ViewBuilder private var activeContent: some View {
        if preparedParts == note.parts, let content = cache[mode] {
            switch content {
            case .html(let html):
                ReaderHTMLPreview(html: html)
            case .blocks(let documents, _):
                ClipOriginalBlocks(note: note, documents: documents, parentSize: sheetParentSize, thumbnails: thumbnails)
                    .id(contentGeneration)
            case .plain(let text):
                ReaderScrollView {
                    Text(text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(LayoutMetrics.large)
                }
            case .media(let sections):
                ClipMediaView(sections: sections, parentSize: sheetParentSize, thumbnails: thumbnails)
            case .links(let links):
                ClipLinksView(links: links, parentSize: sheetParentSize, thumbnails: thumbnails)
            }
        } else {
            ReaderLoadingView()
        }
    }

    private nonisolated static func preparePlainText(for note: Note) -> Prepared {
        let text = note.plainText
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .html(note.htmlDocument) : .plain(text)
    }
}

struct ReaderLoadingView: View {
    @State private var visible = false

    var body: some View {
        ProgressView("reader.loading")
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { visible = true }
            }
    }
}
