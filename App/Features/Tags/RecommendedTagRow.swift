import SwiftUI

/// The original reader header position. Each suggestion has two independent
/// actions, and a dismissal is stored with this clip rather than in view state.
struct RecommendedTagRow: View {
    @EnvironmentObject private var store: LocalLibraryStore
    let note: Note
    let existingTags: [String]
    @State private var dismissed = Set<String>()
    @State private var suggestions: [String] = []
    @State private var ready = false
    @State private var failed = false
    @State private var retry = 0

    private struct Request: Equatable {
        let note: Note
        let tags: [String]
        let revision: Int
        let retry: Int
    }
    private var request: Request { .init(note:note,tags:existingTags,revision:store.listRevision,retry:retry) }

    var body: some View {
        // Keep a concrete mounted view even when there are no candidates.
        // A conditional Group containing EmptyView can skip its task on
        // first appearance. Loading must not depend on the result of loading.
        VStack(alignment:.leading,spacing:0) {
            if !ready && !failed {
                HStack(spacing:LayoutMetrics.small) {
                    ProgressView().controlSize(.small)
                    Text("tags.suggested").font(.caption).foregroundStyle(.secondary)
                }.frame(minHeight:24)
            } else if failed {
                Button { retry += 1; failed = false } label: {
                    Label("tags.suggestionRetry",systemImage:"arrow.clockwise")
                        .font(.caption).foregroundStyle(.secondary)
                }.buttonStyle(.plain)
            } else if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators:false) {
                    HStack(spacing:LayoutMetrics.chipSpacing) {
                        Text("tags.suggested").font(.caption).foregroundStyle(.secondary)
                        ForEach(suggestions, id:\.self) { tag in
                            let color = existingTags.contains { TagColor.key($0) == TagColor.key(tag) }
                                ? store.color(for:tag) : TagSuggestions.color(for:tag)
                            TagChipSurface(color: color) {
                                HStack(spacing: LayoutMetrics.chipContentSpacing) {
                                    Button {
                                        Task {
                                            if await store.acceptTagSuggestion(tag,for:note.id) {
                                                suggestions.removeAll { TagColor.key($0) == TagColor.key(tag) }
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: LayoutMetrics.chipContentSpacing) {
                                            Image(systemName:"plus")
                                                .font(.system(size: LayoutMetrics.chipIcon, weight: .medium))
                                            TagChipLabel(tag: tag, color: color)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(.isButton)
                                    Button {
                                        Task {
                                            if await store.dismissTagSuggestion(tag,for:note.id) {
                                                dismissed.insert(TagColor.key(tag))
                                                suggestions.removeAll { TagColor.key($0) == TagColor.key(tag) }
                                            }
                                        }
                                    } label: {
                                        Image(systemName:"xmark")
                                            .font(.system(size: LayoutMetrics.chipIcon, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(minWidth: LayoutMetrics.chipIcon + LayoutMetrics.chipContentSpacing)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text("tags.dismissSuggestion \(tag)"))
                                }
                            }
                            .disabled(store.libraryWriteBusy)
                        }
                    }
                }
                .accessibilityIdentifier("clip-recommended-tags")
            } else {
                Color.clear.frame(height:0).accessibilityHidden(true)
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .task(id:request) { [request] in
            do {
                let rejected = try await store.dismissedSuggestions(for:request.note.id)
                let worker = Task.detached(priority:.userInitiated) {
                    TagSuggestions.forNote(request.note,existingTags:request.tags,dismissed:rejected)
                }
                let matches = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: { worker.cancel() }
                guard !Task.isCancelled, request == self.request else { return }
                dismissed = rejected
                suggestions = matches
                ready = true
                failed = false
            } catch {
                // Never show unfiltered suggestions if persistent decisions
                // could not be read.
                if !Task.isCancelled { ready = false; failed = true; suggestions = [] }
            }
        }
    }
}
