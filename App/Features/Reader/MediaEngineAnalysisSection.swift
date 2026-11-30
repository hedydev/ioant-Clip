#if os(macOS)
import SwiftUI

struct MediaEngineAnalysisSection: View {
    let source: MediaEngineSource
    @EnvironmentObject private var language: LanguagePreferences
    @AppStorage(LocalMediaEngine.enabledKey) private var enabled = true
    @State private var task: Task<Void, Never>?
    @State private var analysis: LocalMediaEngine.Analysis?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            Label("Media Engine", systemImage: "film").font(.subheadline.weight(.medium))
            if let analysis {
                if let title = analysis.title { Text(verbatim: title).font(.callout) }
                if let duration = analysis.duration {
                    Text(verbatim: "\(duration / 60):" + String(format: "%02d", duration % 60)).font(.caption)
                }
                Text(verbatim: analysis.heights.map { "\($0) px" }.joined(separator: " · ")).font(.caption)
                ModalDescription(key: analysis.directCandidate ? "mediaEngine.candidate" : "mediaEngine.noDirect")
            } else { ModalDescription(key: "mediaEngine.analyzeHint") }
            if let issue { ModalDescription(key: issue) }
            HStack {
                Button {
                    analyze()
                } label: {
                    if task != nil { ProgressView().controlSize(.small) }
                    else { Label { Text(verbatim: language.localized("mediaEngine.analyze")) } icon: { Image(systemName: "magnifyingglass") } }
                }.buttonStyle(.bordered).disabled(task != nil || !enabled)
                if task != nil {
                    Button(language.localized("common.cancel")) { task?.cancel() }.buttonStyle(.bordered)
                }
            }
            if !enabled { ModalDescription(key: "mediaEngine.disabled") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LayoutMetrics.medium)
        .onDisappear { task?.cancel() }
        .onChange(of: enabled) { _, value in if !value { task?.cancel(); analysis = nil } }
        .accessibilityIdentifier("clip-media-engine-analysis")
    }
    private func analyze() {
        guard task == nil, enabled else { return }
        issue = nil
        task = Task {
            defer { task = nil }
            do {
                let result = try await LocalMediaEngine.shared.inspect(source)
                guard !Task.isCancelled else { return }
                analysis = result
            } catch {
                guard !Task.isCancelled else { return }
                issue = (error as? MediaEngineError)?.key ?? "mediaEngine.failed"
            }
        }
    }
}
#endif
