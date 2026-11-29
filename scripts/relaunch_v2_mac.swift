import AppKit
import Foundation

let id = "com.ioant.clip.macos"
let args = CommandLine.arguments
let path = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
let derived = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
guard let target = Bundle(url: path), target.bundleIdentifier == id,
      target.object(forInfoDictionaryKey: "ClipCloudKitDevelopment") as? String == "YES",
      target.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String == "NO",
      target.object(forInfoDictionaryKey: "ClipCloudKitSmoke") as? String == "NO" else { fatalError("Unexpected signed development target") }
let fm = FileManager.default
let support = URL.applicationSupportDirectory
func inventory() throws -> [String:Any] {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["scripts/verify_v2_library.py"]
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0,
          let result = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
        throw NSError(domain:"V2InventoryFailed",code:1)
    }
    return result
}
let oldDaily = derived.appending(path: "CloudKitDevelopment/macOS/Build/Products/Debug/ioant-Clip-macOS.app").resolvingSymlinksInPath()
let oldUnsigned = derived.appending(path: "macOS/Build/Products/Debug/ioant-Clip-macOS.app").resolvingSymlinksInPath()
let oldReview = derived.appending(path: "CloudKitUIReview/macOS/Build/Products/Debug/ioant-Clip-macOS.app").resolvingSymlinksInPath()
let legacyID = "com.ioant.note.macos"
guard NSRunningApplication.runningApplications(withBundleIdentifier: legacyID).isEmpty else {
    fatalError("Legacy installation running; refusing concurrent daily library access")
}
let old = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
for proc in old {
    guard let url = proc.bundleURL?.resolvingSymlinksInPath(), [path.path, oldDaily.path, oldUnsigned.path, oldReview.path].contains(url.path) else {
        fatalError("Unknown Clip installation running; no process terminated")
    }
    if url.path == oldDaily.path {
        guard Bundle(url: url)?.object(forInfoDictionaryKey: "ClipCloudKitDevelopment") as? String == "YES" else {
            fatalError("Unrecognized prior daily build")
        }
    }
    if url.path == oldReview.path {
        guard Bundle(url: url)?.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String == "YES" else {
            fatalError("Unknown review process")
        }
    }
}
for proc in old {
    guard proc.terminate() else { fatalError("Clip declined graceful quit") }
}
let deadline = Date().addingTimeInterval(15)
while old.contains(where: { !$0.isTerminated }) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard old.allSatisfy(\.isTerminated) else { fatalError("Clip still running; no force kill") }
let before = try inventory()
guard let legacy = before["legacy"] as? NSDictionary, let oldIDs = before["v2IDs"] as? [String] else {
    fatalError("Invalid prior inventory")
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
process.arguments = ["-n", "-a", path.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("Launch failed") }
let launchDeadline = Date().addingTimeInterval(30)
while Date() < launchDeadline {
    let live = NSRunningApplication.runningApplications(withBundleIdentifier:id).filter { !$0.isTerminated }
    if live.count == 1, let app = live.first, app.bundleURL?.resolvingSymlinksInPath().path == path.path, app.isFinishedLaunching,
       let after = try? inventory(), after["v2Ready"] as? Bool == true {
        guard let afterIDs = after["v2IDs"] as? [String],
              Set(oldIDs).isSubset(of:Set(afterIDs)),
              let afterLegacy = after["legacy"] as? NSDictionary, legacy == afterLegacy else {
            fatalError("Prior V2 IDs or legacy storage changed during launch")
        }
        print("PASS: signed V2 client PID \(app.processIdentifier), prior V2 clips retained: \(oldIDs.count), active V2 clips: \(afterIDs.count)")
        print("PASS: independent V2 schema; no V1 history or cloud enrollment; legacy database/checkpoint fingerprints unchanged")
        exit(0)
    }
    RunLoop.current.run(until:Date().addingTimeInterval(0.2))
}
fatalError("V2 launch not verified; reconcile before repeating")
