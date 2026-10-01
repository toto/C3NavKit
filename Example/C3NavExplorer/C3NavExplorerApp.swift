import C3NavKit
import SwiftUI

@main
struct C3NavExplorerApp: App {
    init() {
        // Keeps offline downloads running in the background; see the Info.plist.
        C3NavBackgroundDownloads.register(identifierPrefix: "ch.kollba.c3navtest.offline")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
