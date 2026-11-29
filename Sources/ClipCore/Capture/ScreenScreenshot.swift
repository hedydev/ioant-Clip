import Foundation

/// Bounded screenshot payloads use the existing image-note format and sync path.
public enum ScreenScreenshot {
    public static let maxBytes = 16 * 1024 * 1024
    public static let maxPixels = 24_000_000
    public enum Failure: Error, Equatable {
        case invalidImage, tooLarge
    }
    public static func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw Failure.invalidImage }
        guard width <= maxPixels / height else { throw Failure.tooLarge }
    }
    public static func part(png: Data) throws -> NotePart {
        guard png.count <= maxBytes else { throw Failure.tooLarge }
        guard png.count > 8, png.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]) else {
            throw Failure.invalidImage
        }
        return NotePart(image: png, imageMIME: "image/png", captureMode: "screen-screenshot")
    }
}
