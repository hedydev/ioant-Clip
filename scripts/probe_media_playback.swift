import Foundation
import AVFoundation

@main struct Probe {
    @MainActor static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 3, let endpoint = URL(string:args[1]),
                  endpoint.scheme == "http", endpoint.host == "127.0.0.1",
                  let token = readLine(), token.count == 43,
                  let sourceURL = URL(string:args[2]),let source = MediaEngineSource(sourceURL) else {
                throw MediaEngineError.invalid
            }
            let client = MediaServerClient(tokenProvider:{ url in
                guard url == endpoint else { throw MediaEngineError.invalid }
                return token
            })
            try await client.check(endpoint:endpoint.absoluteString)
            let media = try await client.prepare(source,endpoint:endpoint.absoluteString)
            let player = AVPlayer(url:media.url)
            player.isMuted = true
            player.play()
            defer { player.pause(); player.replaceCurrentItem(with:nil) }
            let deadline = ContinuousClock.now + .seconds(15)
            while player.currentTime().seconds < 0.6 {
                guard ContinuousClock.now < deadline,player.currentItem?.status != .failed else {
                    throw MediaEngineError.failed
                }
                try await Task.sleep(for:.milliseconds(100))
            }
            let exported = media.url.deletingLastPathComponent().appending(path:"export-test.mp4")
            try FileManager.default.copyItem(at:media.url,to:exported)
            guard try Data(contentsOf:exported) == Data(contentsOf:media.url) else { throw MediaEngineError.invalid }
            print("NATIVE_MP4_PLAYBACK_PASS bytes=\(media.bytes) played_seconds=\(player.currentTime().seconds) export_bytes_verified=true")
        } catch {
            print("NATIVE_MP4_PLAYBACK_FAILED",(error as? MediaEngineError)?.key ?? "network_or_fixture_error")
            exit(1)
        }
    }
}
