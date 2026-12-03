import SwiftUI

/// Shared visual metrics for normal tags and recommendation chips.
struct TagChipSurface<Content: View>: View {
    let color: TagColor
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .font(.caption)
            .padding(.horizontal, LayoutMetrics.chipHorizontal)
            .padding(.vertical, LayoutMetrics.xSmall)
            .background(color.swiftUIColor.opacity(0.15), in: Capsule())
    }
}

struct TagChipLabel: View {
    let tag: String
    let color: TagColor
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color.swiftUIColor).frame(width: 7, height: 7)
            Text(verbatim: tag).lineLimit(1)
        }
    }
}

struct TagChip: View {
    let tag: String
    let color: TagColor
    var body: some View {
        TagChipSurface(color: color) {
            TagChipLabel(tag: tag, color: color)
        }
    }
}
struct TagChipRow: View {
    let tags: [String]
    let color: (String) -> TagColor
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: LayoutMetrics.chipSpacing) { ForEach(tags, id: \.self) { TagChip(tag: $0, color: color($0)) } }
        }
    }
}
