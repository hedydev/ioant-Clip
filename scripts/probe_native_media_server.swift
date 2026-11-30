import Foundation
@main struct Probe {
    static func main() async {
        do {
            guard MediaServerConfiguration.localAvailable else { throw MediaEngineError.authorization }
            let endpoint = MediaServerConfiguration.effectiveEndpoint("",preferLocal:true)
            guard endpoint == MediaServerConfiguration.localEndpoint else { throw MediaEngineError.invalid }
            try await MediaServerClient.shared.check(endpoint:endpoint)
            print("NATIVE_MEDIA_SERVER_CONNECTION_PASS", endpoint)
            // Anonymous public metadata only. Never log a URL, credentials or signed media links.
            let url = URL(string:"https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
            if let source = MediaEngineSource(url) {
                do {
                    let result = try await MediaServerClient.shared.inspect(source,endpoint:endpoint)
                    print("NATIVE_MEDIA_SERVER_INSPECT_PASS",result.provider,"heights",result.heights)
                } catch {
                    print("NATIVE_MEDIA_SERVER_INSPECT_BLOCKED",(error as? MediaEngineError)?.key ?? "network_error")
                }
            }
        } catch {
            print("NATIVE_MEDIA_SERVER_CONNECTION_FAILED",(error as? MediaEngineError)?.key ?? "network_error")
            exit(1)
        }
    }
}
