import SwiftUI

/// Only reader scroll surfaces report offsets; horizontal tag rows and
/// archived content layout changes are not gestures.
private struct ReaderScrollHandlerKey: EnvironmentKey {
    static let defaultValue: ((CGFloat) -> Void)? = nil
}
extension EnvironmentValues {
    var readerScrollHandler: ((CGFloat) -> Void)? {
        get { self[ReaderScrollHandlerKey.self] }
        set { self[ReaderScrollHandlerKey.self] = newValue }
    }
}

private struct ReaderHeaderHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat,nextValue: () -> CGFloat) { value = max(value,nextValue()) }
}
private struct ReaderContentOffset: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat,nextValue: () -> CGFloat) { value = nextValue() }
}

/// Keeps the native navigation buttons and the segment picker accessible.
/// The header is measured at its natural height, then clipped proportionally
/// to the actual scroll offset. It is not removed or re-created mid-gesture.
struct ReaderCollapsingHeader<Content: View>: View {
    let progress: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0
    private var fraction: CGFloat { min(1,max(0,progress)) }

    var body: some View {
        #if os(iOS)
        content()
            .fixedSize(horizontal:false,vertical:true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key:ReaderHeaderHeight.self,value:geometry.size.height)
                }
            }
            .onPreferenceChange(ReaderHeaderHeight.self) { value in
                if value > 0 && abs(height-value) > 0.5 { height = value }
            }
            .frame(height:height > 0 ? height*(1-fraction) : nil,alignment:.top)
            .clipped()
            .opacity(Double(1-fraction))
            .allowsHitTesting(fraction < 0.95)
            .accessibilityHidden(fraction >= 0.95)
        #else
        content()
        #endif
    }
}

/// Report genuine native scroll geometry on iOS 18+, and use a local
/// coordinate-space fallback for the iOS 17 deployment target.
struct ReaderScrollView<Content: View>: View {
    @Environment(\.readerScrollHandler) private var report
    @Namespace private var space
    @ViewBuilder let content: () -> Content
    var body: some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            ScrollView { content() }
                .onScrollGeometryChange(for:CGFloat.self) { geometry in
                    max(0,geometry.contentOffset.y + geometry.contentInsets.top)
                } action: { _,offset in report?(offset) }
        } else {
            ScrollView {
                content().background {
                    GeometryReader { geometry in
                        Color.clear.preference(key:ReaderContentOffset.self,value:max(0,-geometry.frame(in:.named(space)).minY))
                    }
                }
            }
            .coordinateSpace(name:space)
            .onPreferenceChange(ReaderContentOffset.self) { report?($0) }
        }
        #else
        ScrollView { content() }
        #endif
    }
}
