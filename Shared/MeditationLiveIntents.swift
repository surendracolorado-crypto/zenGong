import AppIntents
import Foundation

@MainActor
final class MeditationIntentBridge {
    static let shared = MeditationIntentBridge()
    var onTogglePauseResume: (() -> Void)?
    var onResetSession: (() -> Void)?
    private init() {}
}

struct ToggleMeditationIntent: LiveActivityIntent {
    nonisolated(unsafe) static var title: LocalizedStringResource = "Pause or Resume Meditation"
    nonisolated(unsafe) static var description = IntentDescription("Toggles the active Zen Gong meditation timer.")
    nonisolated(unsafe) static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            MeditationIntentBridge.shared.onTogglePauseResume?()
        }
        return .result()
    }
}

struct EndMeditationIntent: LiveActivityIntent {
    nonisolated(unsafe) static var title: LocalizedStringResource = "End Meditation Session"
    nonisolated(unsafe) static var description = IntentDescription("Stops and resets the current Zen Gong meditation timer.")
    nonisolated(unsafe) static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            MeditationIntentBridge.shared.onResetSession?()
        }
        return .result()
    }
}
