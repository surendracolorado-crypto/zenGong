import SwiftUI

@main
struct ZenGongApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = GongAudioEngine.shared
        _ = GongNotificationFallbackManager.shared
        GongNotificationFallbackManager.shared.requestAuthorization()
        let vm = MeditationTimerViewModel.shared
        vm.restorePersistedSessionIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                MeditationTimerViewModel.shared.handleForegroundCatchUp()
            }
        }
    }
}
