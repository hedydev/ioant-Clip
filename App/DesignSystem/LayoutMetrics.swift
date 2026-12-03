import SwiftUI

/// Shared spacing scale; platform-specific navigation sizing belongs to features.
enum LayoutMetrics {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
    static let panel: CGFloat = 20
    static let chipHorizontal: CGFloat = 10
    static let chipVertical: CGFloat = 6
    static let chipSpacing: CGFloat = 5
    static let chipIcon: CGFloat = 8
    static let chipContentSpacing: CGFloat = 4
}

/// Consistent content edges for the library, independent of system toolbar chrome.
enum LibraryLayoutMetrics {
    static let contentInset: CGFloat = LayoutMetrics.large
}

/// In-content actions (not native navigation/toolbar items). HIG recommended
/// hit regions: 44pt on iPhone/iPad, 28pt on Mac. Symbol size is a separate role.
enum ClipControlMetrics {
    #if os(iOS)
    static let actionTarget: CGFloat = 44
    static let actionSymbol: CGFloat = 20
    #else
    static let actionTarget: CGFloat = 28
    static let actionSymbol: CGFloat = 16
    #endif
}

private struct ClipActionLabel: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var symbolSize = ClipControlMetrics.actionSymbol
    func body(content: Content) -> some View {
        content
            .font(.system(size: symbolSize, weight: .medium))
            .frame(minWidth: ClipControlMetrics.actionTarget, minHeight: ClipControlMetrics.actionTarget)
            .contentShape(Rectangle())
    }
}

extension View {
    /// Apply inside Button/Menu labels so the enlarged area is interactive.
    func clipActionLabel() -> some View { modifier(ClipActionLabel()) }
}
