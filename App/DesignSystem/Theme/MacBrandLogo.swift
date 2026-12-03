#if os(macOS)
import SwiftUI
import AppKit
import CoreGraphics

/// Resample the original asset once for the physical display resolution.
@MainActor struct MacBrandLogo: View {
    let side: CGFloat
    let displayScale: CGFloat
    private static let cache = NSCache<NSString,NSImage>()
    private var raster: NSImage? {
        let pixels = max(1,Int((side*max(1,displayScale)).rounded()))
        let key = "\(pixels):\(side)" as NSString
        if let cached = Self.cache.object(forKey:key) { return cached }
        guard let source = NSImage(named:"ClipBrandLogo"),
              let cg = source.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let colorSpace = CGColorSpace(name:CGColorSpace.sRGB),
              let context = CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,
                                      space:colorSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        let rect = CGRect(x:0,y:0,width:CGFloat(pixels),height:CGFloat(pixels))
        let radius = CGFloat(pixels)/4
        context.addPath(CGPath(roundedRect:rect,cornerWidth:radius,cornerHeight:radius,transform:nil))
        context.clip()
        context.draw(cg,in:rect)
        guard let image = context.makeImage() else { return nil }
        let result = NSImage(cgImage:image,size:NSSize(width:side,height:side))
        Self.cache.setObject(result,forKey:key)
        return result
    }
    var body: some View {
        Group {
            if let raster {
                Image(nsImage:raster).renderingMode(.original).resizable().interpolation(.high)
            } else {
                Image("ClipBrandLogo").renderingMode(.original).resizable().interpolation(.high)
            }
        }
        .scaledToFit()
        .frame(width:side,height:side)
        .accessibilityHidden(true)
    }
}
#endif
