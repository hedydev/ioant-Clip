import Foundation
public enum ClipPurchasePolicy {
    public enum Access: Equatable, Sendable { case notConfigured, free, pro, unverified }
    public static let freeLocalClipLimit = 15
    public static let freeCustomTagLimit = 3
    public static func maximumCustomTags(for access: Access) -> Int? { access == .pro ? nil : freeCustomTagLimit }
    public enum LimitError: Swift.Error, Equatable, Sendable { case localClipLimit, customTagLimit }
    public static func maximumLocalClips(for access: Access) -> Int? {
        // Existing unpaid development/preview lanes are deliberately unrestricted.
        switch access {
        case .notConfigured, .pro: nil
        case .free, .unverified: freeLocalClipLimit
        }
    }
    public static func permitsCloudActivation(for access: Access) -> Bool {
        access == .pro || access == .notConfigured
    }
    public static func permitsMarkers(for access: Access) -> Bool { access == .pro }
    public static func markerForEdit(access: Access, existing: ClipMarker?, requested: ClipMarker?) -> ClipMarker? {
        permitsMarkers(for: access) ? requested : existing
    }
    public struct Evidence: Sendable {
        public let productID: String
        public let verified: Bool
        public let nonConsumable: Bool
        public let revoked: Bool
        public init(productID: String, verified: Bool, nonConsumable: Bool, revoked: Bool) {
            self.productID = productID; self.verified = verified; self.nonConsumable = nonConsumable; self.revoked = revoked
        }
    }
    public static func access(productID: String?, evidence: [Evidence]) -> Access {
        guard let productID, !productID.isEmpty else { return .notConfigured }
        let matching = evidence.filter { $0.productID == productID }
        if matching.contains(where: { $0.verified && $0.nonConsumable && !$0.revoked }) { return .pro }
        return matching.contains(where: { !$0.verified }) ? .unverified : .free
    }
}
