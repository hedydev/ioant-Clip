import SwiftUI

/// A single visual token for every actual tag, independently of its row's
/// navigation, selection or touch target. Width follows the label and actions.
struct TagChipSurface<Content: View>: View {
    @Environment(\.clipTheme) private var theme
    let color: TagColor
    var selected = false
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var minimumHeight: CGFloat = 26
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .font(.system(size: labelSize))
            .foregroundStyle(.primary)
            .padding(.horizontal, LayoutMetrics.chipHorizontal)
            .padding(.vertical, LayoutMetrics.chipVertical)
            .frame(minHeight: minimumHeight)
            .background(color.swiftUIColor.opacity(0.15), in: Capsule())
            .overlay {
                if selected {
                    Capsule().strokeBorder(theme.action, lineWidth: 1)
                }
            }
    }
}

struct TagChipLabel: View {
    let tag: String
    let color: TagColor
    var body: some View {
        HStack(spacing: LayoutMetrics.chipContentSpacing) {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: LayoutMetrics.chipIcon, height: LayoutMetrics.chipIcon)
                .accessibilityHidden(true)
            Text(verbatim: tag).lineLimit(1)
        }
    }
}

struct TagChip: View {
    let tag: String
    let color: TagColor
    var selected = false
    var body: some View {
        TagChipSurface(color: color, selected: selected) {
            TagChipLabel(tag: tag, color: color)
        }
    }
}

struct TagChipRow: View {
    let tags: [String]
    let color: (String) -> TagColor
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: LayoutMetrics.chipSpacing) {
                ForEach(tags, id: \.self) { TagChip(tag: $0, color: color($0)) }
            }
        }
    }
}
