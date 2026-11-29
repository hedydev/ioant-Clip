import SwiftUI

struct ClipListRow: View {
    @Environment(\.displayScale) private var displayScale
    let note: SQLiteNoteRepository.Row
    let selecting: Bool
    let checked: Bool
    let color: (String) -> TagColor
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
                    .font(.headline)
                    .lineLimit(2)
                    .overlay(alignment: .topLeading) {
                        if let marker = note.marker {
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
                if !summary.isEmpty { Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: LayoutMetrics.small) { metadata }
                    VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) { metadata }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                if !note.tags.isEmpty { TagChipRow(tags: note.tags, color: color) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, LayoutMetrics.xSmall)
        .padding(.horizontal, LayoutMetrics.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            // Explicit horizontal hairline; Divider can choose a vertical axis
            // inside an HStack-backed overlay.
            Rectangle()
                .fill(Color.secondary.opacity(0.25))
                .frame(height: 1 / max(displayScale, 1))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, LayoutMetrics.xSmall)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var metadata: some View {
        ClipTimestampView(date: note.createdAt)
        if let source { Text(verbatim: source).lineLimit(1).truncationMode(.middle) }
    }
}
