import SwiftUI

@main
struct ZenGongApp: App {
    init() {
        _ = GongNotificationFallbackManager.shared
        let vm = MeditationTimerViewModel.shared
        vm.restorePersistedSessionIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
