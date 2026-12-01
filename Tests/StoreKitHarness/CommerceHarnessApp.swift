import SwiftUI

// Deliberately separate identity and no Clip database, CloudKit or browser extensions.
@main struct CommerceHarnessApp: App {
    var body: some Scene {
        WindowGroup("Clip StoreKit Local Test") {
            Text("Isolated StoreKit test host")
        }
    }
}
