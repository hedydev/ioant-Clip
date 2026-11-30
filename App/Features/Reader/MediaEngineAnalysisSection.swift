import AVKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct MediaEngineAnalysisSection: View {
    let source: MediaEngineSource
    @EnvironmentObject private var language: LanguagePreferences
    @AppStorage("ioant.clip.mediaEngine.enabled.v1") private var enabled = true
    @AppStorage(MediaServerConfiguration.endpointKey) private var configuredServer = ""
    @AppStorage(MediaServerConfiguration.localPreferredKey) private var preferLocal = true
    private var serverEndpoint: String { MediaServerConfiguration.effectiveEndpoint(configuredServer,preferLocal:preferLocal) }
    @State private var task: Task<Void, Never>?
    @State private var workingKey = "mediaEngine.analyze"
    @State private var analysis: MediaEngineAnalysis?
    @State private var prepared: MediaEnginePreparedMedia?
    @State private var player: AVPlayer?
    @State private var exportDocument: MediaEngineExportDocument?
    @State private var exporting = false
    @State private var issue: String?

    private var available: Bool {
        if !serverEndpoint.isEmpty { return true }
        #if os(macOS)
        return enabled
        #else
        return false
        #endif
    }
    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            Label(serverEndpoint.isEmpty ? "Media Engine" : "Media Server", systemImage: "film").font(.subheadline.weight(.medium))
            if !serverEndpoint.isEmpty {
                Text(verbatim:serverEndpoint).font(.caption2).foregroundStyle(.secondary)
            }
            if let analysis {
                if let title = analysis.title { Text(verbatim: title).font(.callout) }
                if let duration = analysis.duration {
                    Text(verbatim: "\(duration / 60):" + String(format: "%02d", duration % 60)).font(.caption)
                }
                Text(verbatim: analysis.heights.map { "\($0) px" }.joined(separator: " · ")).font(.caption)
                ModalDescription(key: analysis.directCandidate ? "mediaEngine.candidate" : "mediaEngine.noDirect")
            } else { ModalDescription(key: "mediaEngine.analyzeHint") }
            if let player, let item = player.currentItem {
                VideoPlayer(player: player)
                    .frame(height: 250)
                    .onReceive(item.publisher(for: \.status).receive(on: RunLoop.main)) {
                        if $0 == .failed { issue = "mediaServer.playerFailed"; releasePlayback() }
                    }
            }
            if let prepared {
                Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(prepared.bytes), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ModalDescription(key: "mediaEngine.temporaryHint")
            ModalDescription(key: "mediaServer.authorizedMedia")
            if let issue {
                ModalDescription(key: issue)
                if ["mediaEngine.botCheck","mediaEngine.authorization","mediaEngine.accessDenied","mediaEngine.protectedMedia","mediaEngine.rateLimited"].contains(issue) {
                    Link(destination:source.url) {
                        Label { Text(verbatim:language.localized("mediaServer.playAtSource")) } icon: { Image(systemName:"arrow.up.right") }
                    }
                }
            }
            if task != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(verbatim: language.localized(workingKey)).font(.caption)
                    Spacer()
                    Button(language.localized("common.cancel")) { task?.cancel() }.buttonStyle(.bordered)
                }
            }
            HStack {
                Button { analyze() } label: {
                    Label { Text(verbatim: language.localized("mediaEngine.analyze")) } icon: { Image(systemName: "magnifyingglass") }
                }
                if player == nil {
                    Button { prepare(export: false) } label: {
                        Label { Text(verbatim: language.localized("reader.media.play")) } icon: { Image(systemName: "play") }
                    }
                } else {
                    Button { releasePlayback() } label: {
                        Label { Text(verbatim: language.localized("mediaEngine.release")) } icon: { Image(systemName: "stop") }
                    }
                }
                Button { prepare(export: true) } label: {
                    Label { Text(verbatim: language.localized("reader.media.saveFile")) } icon: { Image(systemName: "arrow.down.to.line") }
                }
            }
            .buttonStyle(.bordered)
            .disabled(task != nil || !available || exporting)
            if !available {
                #if os(macOS)
                ModalDescription(key: "mediaEngine.disabled")
                #else
                ModalDescription(key: "mediaServer.setupHint")
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LayoutMetrics.medium)
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .mpeg4Movie,
                      defaultFilename: "Clip-" + source.videoID + ".mp4") { result in
            exportDocument = nil
            if player == nil { prepared = nil }
            if case .failure = result { issue = "reader.media.exportFailed" }
        }
        .onDisappear { task?.cancel(); releasePlayback() }
        .onChange(of: enabled) { _, value in
            if !value && serverEndpoint.isEmpty { task?.cancel(); analysis = nil; releasePlayback() }
        }
        .onChange(of: serverEndpoint) { _, _ in
            task?.cancel(); analysis = nil; releasePlayback()
        }
        .accessibilityIdentifier("clip-media-engine-analysis")
    }

    private func releasePlayback() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        prepared = nil
    }

    private func analyze() {
        guard task == nil, available else { return }
        issue = nil
        workingKey = "mediaEngine.analyze"
        task = Task {
            defer { task = nil }
            do {
                let result: MediaEngineAnalysis
                if !serverEndpoint.isEmpty {
                    result = try await MediaServerClient.shared.inspect(source,endpoint:serverEndpoint)
                } else {
                    #if os(macOS)
                    result = try await LocalMediaEngine.shared.inspect(source)
                    #else
                    throw MediaEngineError.unavailable
                    #endif
                }
                try Task.checkCancellation()
                analysis = result
            } catch {
                guard !Task.isCancelled else { return }
                issue = (error as? MediaEngineError)?.key ?? "mediaEngine.failed"
            }
        }
    }

    private func prepare(export: Bool) {
        guard task == nil, available, !exporting else { return }
        issue = nil
        workingKey = "mediaEngine.preparing"
        task = Task {
            defer { task = nil }
            do {
                let media: MediaEnginePreparedMedia
                if let prepared { media = prepared }
                else if !serverEndpoint.isEmpty {
                    media = try await MediaServerClient.shared.prepare(source,endpoint:serverEndpoint)
                } else {
                    #if os(macOS)
                    media = try await LocalMediaEngine.shared.prepare(source)
                    #else
                    throw MediaEngineError.unavailable
                    #endif
                }
                try Task.checkCancellation()
                prepared = media
                if export {
                    let document = try await Task.detached(priority: .userInitiated) {
                        let data = try Data(contentsOf: media.url, options: .mappedIfSafe)
                        guard data.count == media.bytes else { throw MediaEngineError.invalid }
                        return MediaEngineExportDocument(data: data)
                    }.value
                    try Task.checkCancellation()
                    exportDocument = document
                    exporting = true
                } else {
                    let next = AVPlayer(url: media.url)
                    player = next
                    next.play()
                }
            } catch {
                if player == nil { prepared = nil }
                guard !Task.isCancelled else { return }
                issue = (error as? MediaEngineError)?.key ?? "mediaEngine.failed"
            }
        }
    }
}

private struct MediaEngineExportDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.mpeg4Movie]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
