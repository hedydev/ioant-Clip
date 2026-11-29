#if os(macOS)
import SwiftUI
import CoreGraphics

/// The frozen, already authorized image is the only crop source. No live screen polling.
struct ScreenshotRegionSheet: View {
    let draft: ScreenshotDraft
    let save: (CGRect) -> Void
    let cancel: () -> Void
    @State private var start: CGPoint?
    @State private var end: CGPoint?
    @State private var preview = CGSize.zero

    private var pixelRect: CGRect? {
        guard let start, let end else { return nil }
        return ScreenScreenshot.cropRect(start: start, end: end, preview: preview,
                                         width: draft.image.width, height: draft.image.height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("library.screenshot.region").font(.headline)
            Text("library.screenshot.drag").foregroundStyle(.secondary)
            GeometryReader { geometry in
                let scale = min(geometry.size.width / CGFloat(draft.image.width),
                                geometry.size.height / CGFloat(draft.image.height))
                let size = CGSize(width: CGFloat(draft.image.width) * scale, height: CGFloat(draft.image.height) * scale)
                ZStack(alignment: .topLeading) {
                    Image(decorative: draft.image, scale: 1).resizable().frame(width: size.width, height: size.height)
                    if let start, let end {
                        let x = min(start.x, end.x), y = min(start.y, end.y)
                        Rectangle().fill(.white.opacity(0.15))
                            .overlay { Rectangle().strokeBorder(.white, lineWidth: 2) }
                            .frame(width: abs(end.x - start.x), height: abs(end.y - start.y))
                            .offset(x: x, y: y)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    start = clamp(value.startLocation, size)
                    end = clamp(value.location, size)
                })
                .onChange(of: size, initial: true) { _, newSize in
                    preview = newSize
                    start = nil
                    end = nil
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                if let rect = pixelRect {
                    Text(verbatim: "\(Int(rect.width)) × \(Int(rect.height)) px")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("common.cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("common.save") { if let rect = pixelRect { save(rect) } }
                    .keyboardShortcut(.defaultAction).disabled(pixelRect == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 880, minHeight: 360, idealHeight: 600)
    }

    private func clamp(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), size.width), y: min(max(p.y, 0), size.height))
    }
}
#endif
