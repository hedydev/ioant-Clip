import Foundation
@main struct UpdatePolicyTest {
    static func main() throws {
        let endpoint = URL(string: "https://updates.example.com/updates.json")!
        let notes = Dictionary(uniqueKeysWithValues: ["en","zh-Hans","zh-Hant","ja","ko"].map { ($0, ["Test"]) })
        func release(_ channel: UpdateChannel = .macTest, _ version: String = "1.0.0", _ build: Int = 11, _ minimum: String = "14.0", _ url: String = "https://updates.example.com/download") -> UpdateRelease {
            .init(channel:channel,version:version,build:build,minimumOS:minimum,url:url,notes:notes)
        }
        func feed(_ releases: [UpdateRelease]) throws -> Data { try JSONEncoder().encode(UpdateFeed(schemaVersion:1,releases:releases)) }
        let policy = UpdatePolicy(channel:.macTest,version:"1.0.0",build:10,os:"14.5",endpoint:endpoint)
        let newer = release()
        let candidate = try policy.candidate(feed([newer, release(.macDirect,"9.0.0")]))
        precondition(candidate == newer)
        let old = try policy.candidate(feed([release(.macTest,"1.0.0",9)]))
        precondition(old == nil)
        let incompatible = try policy.candidate(feed([release(.macTest,"2.0.0",1,"15.0")]))
        precondition(incompatible == nil)
        let publicPolicy = UpdatePolicy(channel:.macStore,version:"1.0.0",build:10,os:"14.5",endpoint:endpoint)
        let same = try publicPolicy.candidate(feed([release(.macStore,"1.0.0",99,"14","https://apps.apple.com/app/id123")]))
        precondition(same == nil)
        for invalid in [release(.macTest,"1.0.1",11,"14","http://updates.example.com/x"),release(.macTest,"1.0.1",11,"14","https://evil.example/x"),release(.macTest,"1.0.1",11,"14","https://user@updates.example.com/x")] {
            do { _ = try policy.candidate(feed([invalid])); preconditionFailure("unsafe URL accepted") } catch {}
        }
        do { _ = try policy.candidate(feed([newer,newer])); preconditionFailure("duplicate channel accepted") } catch {}
        let productionEndpoint = URL(string: "https://clip.ioant.com/updates.json")!
        let store = UpdatePolicy(channel: .macStore, version: "0.1.0", build: 1, os: "14.5", endpoint: productionEndpoint)
        let internalBuild = UpdatePolicy(channel: .macTest, version: "0.1.0", build: 1, os: "14.5", endpoint: productionEndpoint)
        let publicRelease = release(.macStore, "0.2.0", 2, "14", "https://apps.apple.com/app/id123")
        let privateRelease = release(.macTest, "0.1.0", 2, "14", "https://clip.ioant.com/downloads.html")
        let publicCandidate = try store.candidate(feed([publicRelease, privateRelease]))
        let privateCandidate = try internalBuild.candidate(feed([publicRelease, privateRelease]))
        let empty = try store.candidate(feed([]))
        let crossChannel = try internalBuild.candidate(feed([publicRelease]))
        precondition(publicCandidate == publicRelease && privateCandidate == privateRelease)
        precondition(empty == nil && crossChannel == nil)
        for badURL in ["https://apps.apple.com/", "https://apps.apple.com/app/idabc", "https://clip.ioant.com/downloads.html"] {
            do {
                _ = try store.candidate(feed([release(.macStore,"0.2.0",2,"14",badURL)]))
                preconditionFailure("Invalid App Store destination accepted")
            } catch {}
        }
        let now = Date()
        precondition(UpdatePolicy.shouldCheck(last:nil,now:now,force:false))
        precondition(!UpdatePolicy.shouldCheck(last:now,now:now,force:false))
        precondition(UpdatePolicy.shouldCheck(last:now,now:now,force:true))
        precondition(UpdatePolicy.shouldNotify(newer,ignored:nil,snoozed:nil,until:nil,now:now))
        precondition(!UpdatePolicy.shouldNotify(newer,ignored:newer.identifier,snoozed:nil,until:nil,now:now))
        precondition(!UpdatePolicy.shouldNotify(newer,ignored:nil,snoozed:newer.identifier,until:now.addingTimeInterval(86400),now:now))
        precondition(UpdatePolicy.shouldNotify(release(.macTest,"1.0.1"),ignored:newer.identifier,snoozed:newer.identifier,until:now.addingTimeInterval(86400),now:now))
        precondition(UpdateVersion("1.10.0")! > UpdateVersion("1.9.9")!)
        precondition(UpdateVersion("1.0") == UpdateVersion("1.0.0"))
        print("PASS: channel isolation, numeric version/build, OS compatibility, URL validation, reminders and throttle")
    }
}
