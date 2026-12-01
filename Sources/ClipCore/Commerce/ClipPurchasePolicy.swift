import Foundation
public enum ClipPurchasePolicy {
    public enum Access: Equatable, Sendable { case notConfigured, free, pro, unverified }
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
