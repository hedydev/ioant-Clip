import AppKit
import Foundation

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let cache = URL(fileURLWithPath: "/Volumes/LunaDrive/DeveloperCache/projects/ioant-clip/DerivedData")
let legacyCache = URL(fileURLWithPath: "/Volumes/LunaDrive/DeveloperCache/projects/ioant-note/DerivedData")
let ids: Set<String> = ["com.ioant.clip.macos", "com.ioant.note.macos", "com.ioant.clip.ios", "com.ioant.note.ios"]
let live = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(ids.contains) == true }
var paths = Set<URL>()
for app in live {
    if let url = app.bundleURL?.resolvingSymlinksInPath() {
        paths.insert(url)
        print("RUNNING pid=\(app.processIdentifier) name=\(app.localizedName ?? "") path=\(url.path)")
    }
}
let query = Process()
let pipe = Pipe()
query.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
query.arguments = ["-0", "kMDItemCFBundleIdentifier == 'com.ioant.clip.macos' || kMDItemCFBundleIdentifier == 'com.ioant.note.macos' || kMDItemFSName == 'ioant-Clip-macOS.app' || kMDItemFSName == 'ioant-Note-macOS.app' || kMDItemFSName == 'ioant-Clip-iOS.app' || kMDItemFSName == 'ioant-Note-iOS.app'"]
query.standardOutput = pipe
try query.run()
let data = pipe.fileHandleForReading.readDataToEndOfFile()
query.waitUntilExit()
for item in String(decoding: data, as: UTF8.self).split(separator: "\0") {
    paths.insert(URL(fileURLWithPath: String(item)).resolvingSymlinksInPath())
}
for base in [cache, legacyCache, root.appendingPathComponent("DerivedData"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), URL(fileURLWithPath: "/Applications")] {
    if let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
        for case let url as URL in e where url.pathExtension == "app" && ["ioant-Clip-macOS", "ioant-Note-macOS", "ioant-Clip", "ioant-Clip-iOS", "ioant-Note-iOS"].contains(url.deletingPathExtension().lastPathComponent) {
            paths.insert(url.resolvingSymlinksInPath())
        }
    }
}
for url in paths.sorted(by: { $0.path < $1.path }) {
    guard let b = Bundle(url: url), let id = b.bundleIdentifier, ids.contains(id) else { continue }
    let active = live.contains { $0.bundleURL?.resolvingSymlinksInPath() == url }
    let icon = b.object(forInfoDictionaryKey: "CFBundleIconFile") as? String ?? ""
    let iconName = b.object(forInfoDictionaryKey: "CFBundleIconName") as? String ?? ""
    let name = b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ""
    let kind = b.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String ?? ""
    print("APP active=\(active) id=\(id) display=\(name) review=\(kind) icon=\(icon) iconName=\(iconName) path=\(url.path)")
    if active && id.hasSuffix("macos") {
        let source = root.appendingPathComponent("Resources/AppIcons/macOS.xcassets/AppIcon.appiconset/AppIcon-256.png")
        let iconURL = url.appendingPathComponent("Contents/Resources").appendingPathComponent((icon as NSString).deletingPathExtension + ".icns")
        func sample(_ image: NSImage?, name: String) {
            guard let data = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else { print("ICON \(name) unreadable"); return }
            let points = [(0.10,0.10),(0.50,0.50),(0.30,0.35),(0.85,0.85)]
            let colors = points.map { p -> String in
                guard let c = bitmap.colorAt(x: Int(Double(bitmap.pixelsWide-1)*p.0), y: Int(Double(bitmap.pixelsHigh-1)*p.1))?.usingColorSpace(.deviceRGB) else { return "?" }
                return String(format:"%.2f,%.2f,%.2f,%.2f",c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent)
            }
            print("ICON \(name) pixels=\(bitmap.pixelsWide)x\(bitmap.pixelsHigh) samples=\(colors.joined(separator:";"))")
        }
        sample(NSImage(contentsOf: source), name:"source")
        sample(NSImage(contentsOf: iconURL), name:"embedded")
        sample(NSWorkspace.shared.icon(forFile: url.path), name:"LaunchServices")
    }
}
