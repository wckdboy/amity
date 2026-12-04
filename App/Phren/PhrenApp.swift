import SwiftUI

@main
struct PhrenApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .persistentSystemOverlays(.hidden)
        }
        .onChange(of: phase, initial: true) { _, newPhase in
            store.phaseChanged(newPhase)
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if store.life != nil {
                CreatureScreen()
                    .transition(.opacity)
            } else if store.loaded {
                HatchView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 1.2), value: store.life == nil)
    }
}
