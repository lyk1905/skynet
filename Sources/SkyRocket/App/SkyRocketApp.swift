import SwiftUI
import SkyRocketCore

@main
struct SkyRocketApp: App {
    @State private var store = SkyRocketStore()

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .task {
                    if store.settings.autoConnect && store.connectionState == .disconnected {
                        await store.connect()
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1020, height: 700)
        .windowResizability(.contentMinSize)
        #endif
    }
}
