import ActivityKit
import Foundation

struct MeditationActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var activeTimerRange: ClosedRange<Date>?
        var pausedRemainingText: String
        var pausedProgress: Double
        var isRunning: Bool
        var milestoneSubtitle: String
        var nextGongCount: Int
    }

    var totalDurationMinutes: Int
}
