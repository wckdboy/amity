import SwiftUI
import UIKit

@main
struct PhrenApp: App {
    @State private var store = Store()
    @State private var senses = SensorHub()
    @State private var expressive = Expressive()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(senses)
                .environment(expressive)
                .preferredColorScheme(.dark)
                .persistentSystemOverlays(.hidden)
                // Immersive: no clock, battery or focus icons over the creature.
                .statusBarHidden(true)
        }
        .onChange(of: phase, initial: true) { _, newPhase in
            store.phaseChanged(newPhase)
            senseIfLiving(newPhase)
        }
        .onChange(of: store.life != nil) { _, _ in
            senseIfLiving(phase)
        }
    }

    /// Senses run only while a creature is on screen and the app is in front. The session has
    /// already begun in the store by now, so what is sensed lands after it. On background,
    /// every sensor stops; there are no background modes.
    private func senseIfLiving(_ phase: ScenePhase) {
        // Test mode never senses: no permission prompts, nothing read from the world.
        guard !TestMode.isOn else { return }
        if phase == .background || store.life == nil {
            senses.stop()
        } else if phase == .active {
            senses.start(store: store)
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
            } else if let problem = store.recoveryProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            } else if store.canHatch {
                HatchView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 1.2), value: store.life == nil)
        .onAppear {
            // Test runs keep the screen awake, so a long run is not cut short by auto-lock.
            if TestMode.isOn { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}
