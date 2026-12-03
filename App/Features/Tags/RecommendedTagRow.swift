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

    private struct Request: Equatable {
        let note: Note
        let tags: [String]
        let revision: Int
    }
    private var request: Request { .init(note:note,tags:existingTags,revision:store.listRevision) }

    var body: some View {
        Group {
            if ready && !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators:false) {
                    HStack(spacing:LayoutMetrics.chipSpacing) {
                        Text("tags.suggested").font(.caption).foregroundStyle(.secondary)
                        ForEach(suggestions, id:\.self) { tag in
                            let color = existingTags.contains { TagColor.key($0) == TagColor.key(tag) }
                                ? store.color(for:tag) : TagSuggestions.color(for:tag)
                            HStack(spacing:0) {
                                Button {
                                    Task {
                                        if await store.acceptTagSuggestion(tag,for:note.id) {
                                            suggestions.removeAll { TagColor.key($0) == TagColor.key(tag) }
                                        }
                                    }
                                } label: {
                                    HStack(spacing:4) {
                                        Image(systemName:"plus").font(.caption2)
                                        Circle().fill(color.swiftUIColor).frame(width:7,height:7)
                                        Text(verbatim:tag).font(.caption).lineLimit(1)
                                    }.padding(.leading,8).padding(.trailing,6)
                                        .frame(minHeight:ClipControlMetrics.actionTarget)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button {
                                    Task {
                                        if await store.dismissTagSuggestion(tag,for:note.id) {
                                            dismissed.insert(TagColor.key(tag))
                                            suggestions.removeAll { TagColor.key($0) == TagColor.key(tag) }
                                        }
                                    }
                                } label: {
                                    Image(systemName:"xmark").font(.system(size:10,weight:.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth:ClipControlMetrics.actionTarget,minHeight:ClipControlMetrics.actionTarget)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(Text("tags.dismissSuggestion \(tag)"))
                            }
                            .background(color.swiftUIColor.opacity(0.15),in:Capsule())
                            .disabled(store.libraryWriteBusy)
                        }
                    }
                }
            }
        }
        .task(id:request) { [request] in
            do {
                let rejected = try await store.dismissedSuggestions(for:request.note.id)
                let matches = await Task.detached(priority:.utility) {
                    TagSuggestions.forNote(request.note,existingTags:request.tags,dismissed:rejected)
                }.value
                guard !Task.isCancelled, request == self.request else { return }
                dismissed = rejected
                suggestions = matches
                ready = true
            } catch {
                // Never show unfiltered suggestions if persistent decisions
                // could not be read.
                if !Task.isCancelled { ready = false; suggestions = [] }
            }
        }
    }
}
