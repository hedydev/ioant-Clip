import SwiftUI

struct ClipListRow: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var language: LanguagePreferences
    @EnvironmentObject private var store: LocalLibraryStore
    let note: ClipLocalRepository.Row
    let selecting: Bool
    let checked: Bool
    let color: (String) -> TagColor
    var cloudState: ClipCloudLocalState? = nil
    var cloudActivity: ClipCloudActivityStage? = nil
    private var source: String? {
        guard let raw = note.sourceURL else { return nil }
        return URL(string: raw)?.host ?? raw
    }
    var body: some View {
        HStack(alignment: .top, spacing: selecting ? LayoutMetrics.large : LayoutMetrics.small) {
            if selecting {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: LayoutMetrics.chipSpacing) {
                // Markers live in the existing leading gutter. An overlay
                // does not participate in title measurement or line wrapping.
                Text(verbatim: note.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .overlay(alignment: .topLeading) {
                        if store.permitsMarkers, let marker = note.marker {
                            Image(systemName: marker.kind.symbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(marker.color.swiftUIColor)
                                .frame(width: LayoutMetrics.medium, height: 16)
                                .offset(x: -(LayoutMetrics.medium + 2))
                                .accessibilityLabel(Text(marker.kind.label))
                                .allowsHitTesting(false)
                        }
                    }
                let summary = note.summary
                if !summary.isEmpty { Text(verbatim: summary).font(.footnote).foregroundStyle(.secondary).lineSpacing(2).lineLimit(2) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: LayoutMetrics.small) { metadata }
                    VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) { metadata }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if !note.tags.isEmpty { TagChipRow(tags: note.tags, color: color) }
            }
            Spacer(minLength: 0)
            if let cloudActivity {
                CloudActivityIcon(stage:cloudActivity)
                    .frame(width: 16)
            } else if let cloudState, let style = cloudPresentation(cloudState) {
                Image(systemName:style.symbol)
                    .font(.caption)
                    .foregroundStyle(style.key == "sync.v2.reconcileNeeded" ? Color.orange : .secondary)
                    .frame(width: 16)
                    .accessibilityLabel(Text(verbatim: language.localized(style.key)))
                    #if os(macOS)
                    .help(Text(verbatim: language.localized(style.key)))
                    #endif
            }
        }
        .padding(.vertical, LayoutMetrics.small)
        .padding(.horizontal, LibraryLayoutMetrics.contentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            // Explicit horizontal hairline; Divider can choose a vertical axis
            // inside an HStack-backed overlay.
            Rectangle()
                .fill(theme.divider)
                .frame(height: 1 / max(displayScale, 1))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, LayoutMetrics.xSmall)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    private func cloudPresentation(_ state: ClipCloudLocalState) -> (symbol:String,key:String)? {
        switch state {
        case .localOnly,.withdrawn,.deleted: return nil
        case .synchronized: return ("icloud","sync.v2.synced")
        case .localChanges: return ("icloud.and.arrow.up","sync.v2.localChanges")
        case .pending: return ("clock","sync.v2.pendingClip")
        case .stalePending,.reconciliationRequired: return ("exclamationmark.icloud","sync.v2.reconcileNeeded")
        }
    }

    @ViewBuilder private var metadata: some View {
        ClipTimestampView(date: note.createdAt)
        if let source { Text(verbatim: source).lineLimit(1).truncationMode(.middle) }
    }
}
