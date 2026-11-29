import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Bounded screenshot payloads use the existing image-note format and sync path.
public enum ScreenScreenshot {
    public enum Mode: String, CaseIterable, Sendable {
        case region, window, full

        /// Apple's native interactive modes; full captures the main display.
        public var arguments: [String] {
            switch self {
            case .region: return ["-i", "-s", "-x", "-t", "png"]
            case .window: return ["-i", "-w", "-x", "-t", "png"]
            case .full: return ["-m", "-x", "-t", "png"]
            }
        }
    }
    public static let maxBytes = 16 * 1024 * 1024
    public static let maxPixels = 24_000_000
    public enum Failure: Error, Equatable {
        case invalidImage, tooLarge
    }
    public static func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw Failure.invalidImage }
        guard width <= maxPixels / height else { throw Failure.tooLarge }
    }
    /// Map a drag in a fitted image preview (top-left origin) to integral source pixels.
    public static func cropRect(start: CGPoint, end: CGPoint, preview: CGSize, width: Int, height: Int) -> CGRect? {
        guard preview.width.isFinite, preview.height.isFinite, preview.width > 0, preview.height > 0,
              width > 0, height > 0, start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        let x0 = (min(max(min(start.x, end.x), 0), preview.width) / preview.width * w).rounded(.down)
        let y0 = (min(max(min(start.y, end.y), 0), preview.height) / preview.height * h).rounded(.down)
        let x1 = (min(max(max(start.x, end.x), 0), preview.width) / preview.width * w).rounded(.up)
        let y1 = (min(max(max(start.y, end.y), 0), preview.height) / preview.height * h).rounded(.up)
        guard x1 - x0 >= 2, y1 - y0 >= 2 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    public static func part(png: Data, region: Bool = false) throws -> NotePart {
        guard png.count <= maxBytes else { throw Failure.tooLarge }
        guard png.count > 8, png.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]) else {
            throw Failure.invalidImage
        }
        return NotePart(image: png, imageMIME: "image/png", captureMode: region ? "screen-region" : "screen-screenshot")
    }
}
