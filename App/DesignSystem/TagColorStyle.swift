import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension TagColor {
    var swiftUIColor: Color {
        if let rgb {
            return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .teal: return .teal
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        default: return .gray
        }
    }
    var label: LocalizedStringKey {
        switch self {
        case .gray: "color.gray"
        case .red: "color.red"
        case .orange: "color.orange"
        case .yellow: "color.yellow"
        case .green: "color.green"
        case .teal: "color.teal"
        case .blue: "color.blue"
        case .purple: "color.purple"
        case .pink: "color.pink"
        default: "color.custom"
        }
    }
    init?(pickerColor: Color) {
        #if os(macOS)
        guard let color = NSColor(pickerColor).usingColorSpace(.sRGB) else { return nil }
        let components = [color.redComponent, color.greenComponent, color.blueComponent]
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(pickerColor).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        let components = [r, g, b]
        #endif
        guard components.allSatisfy({ $0.isFinite }) else { return nil }
        let hex = components.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
        self.init(rawValue: "#" + hex)
    }
}

extension ClipMarker.Kind {
    var symbol: String { self == .favorite ? "heart.fill" : "star.fill" }
    var label: LocalizedStringKey { self == .favorite ? "editor.marker.favorite" : "editor.marker.important" }
    var defaultColor: TagColor { self == .favorite ? .pink : .yellow }
}

/// Shared native picker: common swatches plus the OS color panel (no alpha).
struct ClipColorPalette: View {
    @Binding var selection: TagColor
    var body: some View {
        HStack(spacing: LayoutMetrics.small) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
                ForEach(TagColor.allCases, id: \.self) { item in
                    Button { selection = item } label: {
                        ZStack {
                            Circle().strokeBorder(selection == item ? Color.primary : .clear, lineWidth: 1.5).frame(width: 29, height: 29)
                            Circle().fill(item.swiftUIColor).frame(width: 23, height: 23)
                        }.frame(width: 34, height: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(Text(item.label))
                        .accessibilityAddTraits(selection == item ? [.isSelected] : [])
                }
            }
            ClipCustomColorPicker(selection: $selection)
        }
    }
}

struct ClipCustomColorPicker: View {
    @Binding var selection: TagColor
    var body: some View {
        ColorPicker("color.custom", selection: Binding(get: { selection.swiftUIColor }, set: {
            if let color = TagColor(pickerColor: $0) { selection = color }
        }), supportsOpacity: false)
        .labelsHidden()
        .accessibilityLabel(Text("color.custom"))
        .help(Text("color.custom"))
    }
}
