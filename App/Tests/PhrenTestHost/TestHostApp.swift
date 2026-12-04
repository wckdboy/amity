import SwiftUI

/// Hosts the on-device unit tests (iOS devices cannot run test bundles without a host app). A
/// separate app with its own bundle id and container, so unit tests never run inside Phren and can
/// never reach the owner's creature.
@main
struct TestHostApp: App {
    var body: some Scene {
        WindowGroup { Text("Phren unit tests") }
    }
}
