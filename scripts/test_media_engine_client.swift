import Foundation
@main struct ClientProbe {
    static func main() async throws {
        let source = MediaEngineSource(URL(string: "https://youtu.be/dQw4w9WgXcQ")!)!
        precondition(source.url.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        for s in ["https://youtube.com.evil.test/watch?v=dQw4w9WgXcQ","http://youtu.be/dQw4w9WgXcQ","https://youtube.com/playlist?list=x","https://x@youtube.com/watch?v=dQw4w9WgXcQ"] {
            precondition(MediaEngineSource(URL(string: s)!) == nil)
        }
        let engine = LocalMediaEngine.shared
        let version = try await engine.installedVersion()
        let cap = try await engine.capabilities()
        precondition(version == cap.pluginVersion && cap.extractorAvailable)
        precondition(cap.prepareAvailable == true && cap.operations.contains("prepare"))
        print("MEDIA_ENGINE_CLIENT_CAPABILITY_PASS v" + version + " prepare=true")
        let result = try await engine.inspect(source)
        precondition(result.videoID == source.videoID && !result.heights.isEmpty)
        print("MEDIA_ENGINE_CLIENT_INSPECT_PASS heights=" + result.heights.map(String.init).joined(separator: ","))
    }
}
