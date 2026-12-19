import SwiftUI
import AVFoundation
import HealthKit
import ActivityKit
import UserNotifications
import UIKit

// MARK: - Tibetan Singing Bowl Synthesizer & Background Audio Engine
@MainActor
final class GongAudioEngine {
    static let shared = GongAudioEngine()

    private var gongFileURL: URL?
    private var silenceFileURL: URL?
    private var keepAlivePlayer: AVAudioPlayer?
    private var activeGongPlayers: [AVAudioPlayer] = []

    private init() {
        prepareSynthesizedAudioFiles()
    }

    func activateBackgroundSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            print("AudioSession error: \(error.localizedDescription)")
        }
    }

    func startKeepAlive() {
        activateBackgroundSession()
        guard let url = silenceFileURL else { return }
        if keepAlivePlayer == nil {
            keepAlivePlayer = try? AVAudioPlayer(contentsOf: url)
            keepAlivePlayer?.numberOfLoops = -1
            keepAlivePlayer?.volume = 0.04
        }
        if keepAlivePlayer?.isPlaying != true {
            keepAlivePlayer?.play()
        }
    }

    func stopKeepAlive() {
        keepAlivePlayer?.stop()
    }

    func playSingleGong() {
        guard let url = gongFileURL else { return }
        activateBackgroundSession()
        activeGongPlayers.removeAll { !$0.isPlaying }

        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.volume = 0.95
            player.prepareToPlay()
            player.play()
            activeGongPlayers.append(player)
        }
    }

    private func prepareSynthesizedAudioFiles() {
        let fileManager = FileManager.default
        let libraryURL = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let soundsDir = libraryURL.appendingPathComponent("Sounds", isDirectory: true)
        try? fileManager.createDirectory(at: soundsDir, withIntermediateDirectories: true)

        let singleGongURL = soundsDir.appendingPathComponent("gong_1x.wav")
        let doubleGongURL = soundsDir.appendingPathComponent("gong_2x.wav")
        let tripleGongURL = soundsDir.appendingPathComponent("gong_3x.wav")
        let silentURL = fileManager.temporaryDirectory.appendingPathComponent("keep_alive_silence.wav")

        let sampleRate = 44100
        if !fileManager.fileExists(atPath: singleGongURL.path) ||
           !fileManager.fileExists(atPath: doubleGongURL.path) ||
           !fileManager.fileExists(atPath: tripleGongURL.path) {

            let oneStrike = synthesizeBowlSamples(sampleRate: Double(sampleRate), duration: 6.2)
            try? writeWAV(samples: oneStrike, sampleRate: UInt32(sampleRate), to: singleGongURL)

            let twoStrikes = mixRepeatedStrikes(base: oneStrike, count: 2, spacingSeconds: 2.85, sampleRate: sampleRate)
            try? writeWAV(samples: twoStrikes, sampleRate: UInt32(sampleRate), to: doubleGongURL)

            let threeStrikes = mixRepeatedStrikes(base: oneStrike, count: 3, spacingSeconds: 2.85, sampleRate: sampleRate)
            try? writeWAV(samples: threeStrikes, sampleRate: UInt32(sampleRate), to: tripleGongURL)
        }

        // Near-silent tone keeps iOS from suspending the session; digital silence often does not.
        var keepAliveSamples = [Int16](repeating: 0, count: sampleRate)
        for i in 0..<sampleRate {
            let t = Double(i) / Double(sampleRate)
            keepAliveSamples[i] = Int16(sin(2.0 * .pi * 40.0 * t) * 700.0)
        }
        try? writeWAV(samples: keepAliveSamples, sampleRate: UInt32(sampleRate), to: silentURL)

        self.gongFileURL = singleGongURL
        self.silenceFileURL = silentURL
    }

    private func mixRepeatedStrikes(base: [Int16], count: Int, spacingSeconds: Double, sampleRate: Int) -> [Int16] {
        let offsetFrames = Int(spacingSeconds * Double(sampleRate))
        let totalFrames = base.count + offsetFrames * (count - 1)
        var mixed = [Int32](repeating: 0, count: totalFrames)

        for strike in 0..<count {
            let start = strike * offsetFrames
            for i in 0..<base.count {
                mixed[start + i] += Int32(base[i])
            }
        }

        return mixed.map { sample in
            let scaled = Int32(Double(sample) * 0.85)
            return Int16(max(Int32(Int16.min), min(Int32(Int16.max), scaled)))
        }
    }

    private func synthesizeBowlSamples(sampleRate: Double, duration: Double) -> [Int16] {
        let totalFrames = Int(sampleRate * duration)
        var samples = [Int16](repeating: 0, count: totalFrames)
        let f0 = 136.1

        let partials: [(Double, Double, Double)] = [
            (1.000, 0.48, 0.55),
            (1.005, 0.24, 0.58),
            (2.760, 0.22, 1.05),
            (2.772, 0.10, 1.12),
            (5.400, 0.09, 2.10),
            (8.930, 0.04, 3.60)
        ]

        for i in 0..<totalFrames {
            let t = Double(i) / sampleRate
            let attack = min(1.0, t / 0.018)
            var signal = 0.0

            for (mult, amp, decay) in partials {
                let freq = f0 * mult
                signal += amp * sin(2.0 * .pi * freq * t) * exp(-decay * t)
            }

            let mallet = 0.18 * sin(2.0 * .pi * 92.0 * t) * exp(-38.0 * t)
            let tailFade = t > (duration - 0.3) ? max(0.0, (duration - t) / 0.3) : 1.0

            let combined = max(-0.98, min(0.98, (signal + mallet) * attack * tailFade * 0.78))
            samples[i] = Int16(combined * Double(Int16.max))
        }
        return samples
    }

    private func writeWAV(samples: [Int16], sampleRate: UInt32, to url: URL) throws {
        var data = Data()
        let dataSize = UInt32(samples.count * 2)
        let riffSize = 36 + dataSize
        let byteRate = sampleRate * 2

        data.append("RIFF".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: riffSize.littleEndian) { Data($0) })
        data.append("WAVEfmt ".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        data.append("data".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })

        samples.withUnsafeBufferPointer { buffer in
            data.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buffer.baseAddress!)
                    .assumingMemoryBound(to: UInt8.self),
                count: Int(dataSize)
            ))
        }
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - HealthKit Mindful Minutes Manager
@MainActor
final class HealthKitManager {
    static let shared = HealthKitManager()
    private let store = HKHealthStore()

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func requestAuthorization() {
        guard isAvailable,
              let mindfulType = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return }
        store.requestAuthorization(toShare: [mindfulType], read: []) { _, _ in }
    }

    func saveMindfulSession(start: Date, end: Date) {
        guard isAvailable,
              end.timeIntervalSince(start) >= 60,
              let mindfulType = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return }

        let sample = HKCategorySample(type: mindfulType, value: 0, start: start, end: end)
        store.save(sample) { _, _ in }
    }
}

// MARK: - Local Notification Dead-Man's-Switch Fallback
@MainActor
final class GongNotificationFallbackManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = GongNotificationFallbackManager()
    private let center = UNUserNotificationCenter.current()
    private let idPrefix = "zen_gong_milestone_"
    private var scheduleGeneration = 0

    private override init() {
        super.init()
        center.delegate = self
    }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func scheduleRemainingMilestones(
        totalMinutes: Int,
        elapsedSeconds: TimeInterval,
        gongCountProvider: @escaping @Sendable (Int) -> Int
    ) {
        cancelAllMilestones {
            Task { @MainActor in
                GongNotificationFallbackManager.shared.enqueueMilestones(
                    totalMinutes: totalMinutes,
                    elapsedSeconds: elapsedSeconds,
                    gongCountProvider: gongCountProvider
                )
            }
        }
    }

    private func enqueueMilestones(
        totalMinutes: Int,
        elapsedSeconds: TimeInterval,
        gongCountProvider: @Sendable (Int) -> Int
    ) {
        scheduleGeneration += 1
        let generation = scheduleGeneration

        let stepCount = max(1, totalMinutes / 5)
        for step in 1...stepCount {
            let minute = step * 5
            let milestoneSeconds = TimeInterval(minute * 60)
            let delta = milestoneSeconds - elapsedSeconds

            guard delta > 0.5 else { continue }
            let gongs = gongCountProvider(minute)
            guard gongs > 0 else { continue }

            let content = UNMutableNotificationContent()
            if minute == totalMinutes {
                content.title = "Session Complete"
                content.body = "\(totalMinutes)-minute meditation finished — 3 closing gongs."
            } else {
                content.title = "\(minute)-Minute Milestone"
                content.body = "\(gongs) \(gongs == 1 ? "gong" : "gongs") • \(totalMinutes - minute)m remaining"
            }

            let soundFileName = "gong_\(min(3, max(1, gongs)))x.wav"
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: soundFileName))

            if #available(iOS 15.0, *) {
                content.interruptionLevel = .timeSensitive
            }

            // Fire shortly after the in-app gong so a live timer can cancel the fallback first.
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1.0, delta + 2.0),
                repeats: false
            )

            let request = UNNotificationRequest(
                identifier: "\(idPrefix)\(generation)_\(minute)",
                content: content,
                trigger: trigger
            )
            center.add(request)
        }
    }

    func cancelMilestone(minute: Int) {
        let prefix = idPrefix
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter {
                $0.hasPrefix(prefix) && GongNotificationFallbackManager.minute(fromMilestoneIdentifier: $0) == minute
            }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request.identifier).filter {
                $0.hasPrefix(prefix) && GongNotificationFallbackManager.minute(fromMilestoneIdentifier: $0) == minute
            }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    func cancelAllMilestones(completion: (@Sendable () -> Void)? = nil) {
        let prefix = idPrefix
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
            DispatchQueue.main.async {
                completion?()
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier.hasPrefix("zen_gong_milestone_") {
            let minute = Self.minute(fromMilestoneIdentifier: notification.request.identifier)
            let handler = NotificationPresentationHandler(completionHandler)
            Task { @MainActor in
                let playedInApp = MeditationTimerViewModel.shared.handleMilestoneNotification(minute: minute)
                handler.call(playedInApp ? [] : [.banner, .sound])
            }
        } else {
            completionHandler([.banner, .sound])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        if identifier.hasPrefix("zen_gong_milestone_") {
            let minute = Self.minute(fromMilestoneIdentifier: identifier)
            Task { @MainActor in
                MeditationTimerViewModel.shared.handleMilestoneNotification(minute: minute)
            }
        }
        completionHandler()
    }

    nonisolated private static func minute(fromMilestoneIdentifier identifier: String) -> Int {
        Int(identifier.split(separator: "_").last ?? "") ?? 0
    }
}

private struct NotificationPresentationHandler: @unchecked Sendable {
    let call: (UNNotificationPresentationOptions) -> Void

    init(_ call: @escaping (UNNotificationPresentationOptions) -> Void) {
        self.call = call
    }
}

// MARK: - Live Activity Lifecycle Controller
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var currentActivity: Activity<MeditationActivityAttributes>?

    private var activeActivity: Activity<MeditationActivityAttributes>? {
        if let currentActivity { return currentActivity }
        currentActivity = Activity<MeditationActivityAttributes>.activities.first
        return currentActivity
    }

    func startOrResume(
        totalMinutes: Int,
        elapsedSeconds: TimeInterval,
        subtitle: String,
        nextGongCount: Int
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let totalSeconds = TimeInterval(totalMinutes * 60)
        let now = Date.now
        let effectiveStart = now.addingTimeInterval(-elapsedSeconds)
        let effectiveEnd = effectiveStart.addingTimeInterval(totalSeconds)

        let state = MeditationActivityAttributes.ContentState(
            activeTimerRange: effectiveStart...effectiveEnd,
            pausedRemainingText: Self.formatRemaining(totalSeconds - elapsedSeconds),
            pausedProgress: min(1.0, elapsedSeconds / totalSeconds),
            isRunning: true,
            milestoneSubtitle: subtitle,
            nextGongCount: nextGongCount
        )

        let content = ActivityContent(state: state, staleDate: effectiveEnd)

        if let activity = activeActivity {
            Task { await activity.update(content) }
        } else {
            let attributes = MeditationActivityAttributes(totalDurationMinutes: totalMinutes)
            currentActivity = try? Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
        }
    }

    func pause(totalMinutes: Int, elapsedSeconds: TimeInterval) {
        guard let activity = activeActivity else { return }
        let totalSeconds = TimeInterval(totalMinutes * 60)
        let remaining = max(0, totalSeconds - elapsedSeconds)

        let state = MeditationActivityAttributes.ContentState(
            activeTimerRange: nil,
            pausedRemainingText: Self.formatRemaining(remaining),
            pausedProgress: min(1.0, elapsedSeconds / totalSeconds),
            isRunning: false,
            milestoneSubtitle: "Paused",
            nextGongCount: 0
        )

        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func end(completed: Bool, totalMinutes: Int) {
        guard let activity = activeActivity else { return }
        let finalState = MeditationActivityAttributes.ContentState(
            activeTimerRange: nil,
            pausedRemainingText: "00:00",
            pausedProgress: 1.0,
            isRunning: false,
            milestoneSubtitle: completed ? "Session Complete — Namaste" : "Session Ended",
            nextGongCount: 0
        )

        let policy: ActivityUIDismissalPolicy = completed
            ? .after(.now.addingTimeInterval(300))
            : .immediate

        Task {
            await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: policy)
        }
        currentActivity = nil
    }

    private static func formatRemaining(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - Persisted Session State
private struct PersistedSessionState: Codable {
    let sessionID: String
    let durationMinutes: Int
    let accumulatedTime: TimeInterval
    let lastResumeTimestamp: TimeInterval?
    let sessionStartTimestamp: TimeInterval?
    let lastChimedMinute: Int
    let isRunning: Bool
}

// MARK: - Timer ViewModel
@MainActor
final class MeditationTimerViewModel: ObservableObject {
    static let shared = MeditationTimerViewModel()

    @Published var selectedDurationMinutes: Int = 60
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isRunning: Bool = false
    @Published var showRemaining: Bool = false
    @Published var keepScreenAwake: Bool = true
    @Published var logToHealthKit: Bool = true
    @Published var statusLabel: String = "Ready — 3 Opening Gongs at Start"
    @Published var rippleTriggerID: UUID? = nil

    private var timer: Timer?
    private var accumulatedTime: TimeInterval = 0
    private var lastResumeDate: Date?
    private var sessionStartDate: Date?
    private var lastChimedMinute: Int = -1
    private var strikeTasks: [Task<Void, Never>] = []
    private var queuedGongSequences: [(count: Int, stopKeepAliveAfter: Bool)] = []
    private var isPlayingGongSequence = false
    private var currentSessionID: String = UUID().uuidString
    private var isApplyingRemoteSync: Bool = false
    private let stateStorageKey = "zen_gong_persisted_session_v1"

    init() {
        MeditationIntentBridge.shared.onTogglePauseResume = { [weak self] in
            self?.toggleStartPause()
        }
        MeditationIntentBridge.shared.onResetSession = { [weak self] in
            self?.reset()
        }
        ZenSyncManager.shared.onSnapshotReceived = { [weak self] snapshot in
            self?.applyRemoteSnapshot(snapshot)
        }
        ZenSyncManager.shared.activate()
    }

    var totalSeconds: TimeInterval {
        TimeInterval(selectedDurationMinutes * 60)
    }

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return min(1.0, elapsedSeconds / totalSeconds)
    }

    var formattedTime: String {
        let displaySeconds = showRemaining
            ? max(0, Int(ceil(totalSeconds - elapsedSeconds)))
            : Int(floor(elapsedSeconds))
        let mins = displaySeconds / 60
        let secs = displaySeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func toggleStartPause() {
        isRunning ? pause() : start()
    }

    func start() {
        if elapsedSeconds >= totalSeconds {
            reset()
        }

        let isFreshStart = (elapsedSeconds == 0 && lastChimedMinute == -1)
        if isFreshStart && !isApplyingRemoteSync {
            currentSessionID = UUID().uuidString
        }
        if sessionStartDate == nil {
            sessionStartDate = Date()
        }
        if logToHealthKit {
            HealthKitManager.shared.requestAuthorization()
        }

        if !isApplyingRemoteSync {
            lastResumeDate = Date()
        } else if lastResumeDate == nil {
            lastResumeDate = Date()
        }

        isRunning = true
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        GongAudioEngine.shared.startKeepAlive()

        GongNotificationFallbackManager.shared.requestAuthorization()
        let durationMinutes = selectedDurationMinutes
        GongNotificationFallbackManager.shared.scheduleRemainingMilestones(
            totalMinutes: durationMinutes,
            elapsedSeconds: elapsedSeconds,
            gongCountProvider: { minute in
                if minute == durationMinutes || minute == 0 {
                    return 3
                } else if minute % 15 == 0 {
                    return 2
                } else if minute % 5 == 0 {
                    return 1
                }
                return 0
            }
        )

        if isFreshStart {
            lastChimedMinute = 0
            statusLabel = "Opening Session — 3 Gongs"
            triggerGongSequence(count: 3)
        } else {
            statusLabel = "In Session"
        }

        let next = nextMilestoneSummary()
        LiveActivityManager.shared.startOrResume(
            totalMinutes: selectedDurationMinutes,
            elapsedSeconds: elapsedSeconds,
            subtitle: next.label,
            nextGongCount: next.count
        )

        timer?.invalidate()
        let sessionTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(sessionTimer, forMode: .common)
        timer = sessionTimer

        persistSessionState()
        broadcastSync(action: .startOrResume)
    }

    func pause() {
        guard isRunning else { return }
        if let resumeDate = lastResumeDate {
            accumulatedTime += Date().timeIntervalSince(resumeDate)
        }
        lastResumeDate = nil
        isRunning = false
        timer?.invalidate()
        cancelPendingStrikes()
        GongAudioEngine.shared.stopKeepAlive()
        GongNotificationFallbackManager.shared.cancelAllMilestones()
        UIApplication.shared.isIdleTimerDisabled = false
        statusLabel = "Paused"

        LiveActivityManager.shared.pause(
            totalMinutes: selectedDurationMinutes,
            elapsedSeconds: accumulatedTime
        )

        persistSessionState()
        broadcastSync(action: .pause)
    }

    func reset() {
        timer?.invalidate()
        cancelPendingStrikes()
        GongAudioEngine.shared.stopKeepAlive()
        GongNotificationFallbackManager.shared.cancelAllMilestones()
        UIApplication.shared.isIdleTimerDisabled = false

        if logToHealthKit, let start = sessionStartDate, elapsedSeconds >= 60 {
            HealthKitManager.shared.saveMindfulSession(start: start, end: Date())
        }

        LiveActivityManager.shared.end(completed: false, totalMinutes: selectedDurationMinutes)

        isRunning = false
        accumulatedTime = 0
        elapsedSeconds = 0
        lastResumeDate = nil
        sessionStartDate = nil
        lastChimedMinute = -1
        statusLabel = "Ready — 3 Opening Gongs at Start"

        clearPersistedSessionState()
        broadcastSync(action: .reset)
    }

    func gongCount(forMinute minute: Int) -> Int {
        if minute == 0 || minute == selectedDurationMinutes {
            return 3
        } else if minute % 15 == 0 {
            return 2
        } else if minute % 5 == 0 {
            return 1
        }
        return 0
    }

    func previewGong() {
        triggerGongSequence(count: 1)
    }

    func restorePersistedSessionIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: stateStorageKey),
              let saved = try? JSONDecoder().decode(PersistedSessionState.self, from: data) else {
            return
        }

        currentSessionID = saved.sessionID
        selectedDurationMinutes = saved.durationMinutes
        accumulatedTime = saved.accumulatedTime
        sessionStartDate = saved.sessionStartTimestamp.map { Date(timeIntervalSince1970: $0) }
        lastChimedMinute = saved.lastChimedMinute

        if saved.isRunning, let resumeTs = saved.lastResumeTimestamp {
            let resumeDate = Date(timeIntervalSince1970: resumeTs)
            let currentElapsed = saved.accumulatedTime + max(0, Date().timeIntervalSince(resumeDate))
            let cap = TimeInterval(saved.durationMinutes * 60)

            if currentElapsed >= cap {
                elapsedSeconds = cap
                finishDueMilestonesBeforeComplete()
                clearPersistedSessionState()
                completeSession()
            } else {
                lastResumeDate = resumeDate
                elapsedSeconds = currentElapsed
                start()
            }
        } else if saved.accumulatedTime > 0 {
            elapsedSeconds = saved.accumulatedTime
            statusLabel = "Paused"
        }
    }

    private func persistSessionState() {
        let snapshot = PersistedSessionState(
            sessionID: currentSessionID,
            durationMinutes: selectedDurationMinutes,
            accumulatedTime: accumulatedTime,
            lastResumeTimestamp: lastResumeDate?.timeIntervalSince1970,
            sessionStartTimestamp: sessionStartDate?.timeIntervalSince1970,
            lastChimedMinute: lastChimedMinute,
            isRunning: isRunning
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: stateStorageKey)
        }
    }

    private func clearPersistedSessionState() {
        UserDefaults.standard.removeObject(forKey: stateStorageKey)
    }

    private func nextMilestoneSummary() -> (label: String, count: Int) {
        let currentMin = Int(elapsedSeconds) / 60
        let nextMin = min(selectedDurationMinutes, ((currentMin / 5) + 1) * 5)
        let count = gongCount(forMinute: nextMin)
        return ("Next: \(nextMin)m (\(count)x \(count == 1 ? "Gong" : "Gongs"))", count)
    }

    private func tick() {
        guard isRunning, let resumeDate = lastResumeDate else { return }
        let current = accumulatedTime + Date().timeIntervalSince(resumeDate)

        if current >= totalSeconds {
            elapsedSeconds = totalSeconds
            finishDueMilestonesBeforeComplete()
            completeSession()
            return
        }

        elapsedSeconds = current
        chimeDueMilestones(upTo: current)
    }

    func handleForegroundCatchUp() {
        guard isRunning else { return }
        tick()
        GongAudioEngine.shared.startKeepAlive()
    }

    @discardableResult
    func handleMilestoneNotification(minute: Int) -> Bool {
        guard isRunning, minute >= 5 else { return false }

        let current = currentElapsedSeconds()
        if current >= totalSeconds || (minute >= selectedDurationMinutes && current + 2.5 >= totalSeconds) {
            elapsedSeconds = totalSeconds
            finishDueMilestonesBeforeComplete()
            completeSession()
            return true
        }

        elapsedSeconds = current
        let alreadyChimed = lastChimedMinute >= minute
        let target = max(current, TimeInterval(minute * 60))
        chimeDueMilestones(upTo: min(target, totalSeconds - 0.01))
        return alreadyChimed || lastChimedMinute >= minute
    }

    private func currentElapsedSeconds() -> TimeInterval {
        if let resumeDate = lastResumeDate, isRunning {
            return accumulatedTime + Date().timeIntervalSince(resumeDate)
        }
        return accumulatedTime
    }

    private func finishDueMilestonesBeforeComplete() {
        let lastIntervalMinute = selectedDurationMinutes - 5
        guard lastIntervalMinute >= 5 else { return }
        chimeDueMilestones(upTo: TimeInterval(lastIntervalMinute * 60))
    }

    private func chimeDueMilestones(upTo elapsed: TimeInterval) {
        let currentWholeMinute = Int(elapsed) / 60
        let lastIntervalMinute = max(0, selectedDurationMinutes - 5)
        let dueMinute = min(lastIntervalMinute, (currentWholeMinute / 5) * 5)
        guard dueMinute >= 5, dueMinute > lastChimedMinute else { return }

        var minute = lastChimedMinute < 5 ? 5 : ((lastChimedMinute / 5) + 1) * 5
        var lastPlayedMinute = lastChimedMinute
        var lastPlayedCount = 0

        while minute <= dueMinute {
            let count = gongCount(forMinute: minute)
            GongNotificationFallbackManager.shared.cancelMilestone(minute: minute)
            if count > 0 {
                triggerGongSequence(count: count)
                lastPlayedMinute = minute
                lastPlayedCount = count
            }
            minute += 5
        }

        lastChimedMinute = dueMinute
        if lastPlayedCount > 0 {
            statusLabel = "\(lastPlayedMinute)m Milestone — \(lastPlayedCount) \(lastPlayedCount == 1 ? "Gong" : "Gongs")"
        }
        persistSessionState()

        let next = nextMilestoneSummary()
        LiveActivityManager.shared.startOrResume(
            totalMinutes: selectedDurationMinutes,
            elapsedSeconds: elapsed,
            subtitle: next.label,
            nextGongCount: next.count
        )
    }

    private func completeSession() {
        isRunning = false
        timer?.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
        lastChimedMinute = selectedDurationMinutes
        statusLabel = "Session Complete — 3 Closing Gongs"

        GongNotificationFallbackManager.shared.cancelAllMilestones()
        LiveActivityManager.shared.end(completed: true, totalMinutes: selectedDurationMinutes)

        if logToHealthKit, let start = sessionStartDate {
            HealthKitManager.shared.saveMindfulSession(start: start, end: Date())
        }
        sessionStartDate = nil

        clearPersistedSessionState()
        triggerGongSequence(count: 3, stopKeepAliveAfter: true)
        broadcastSync(action: .complete)
    }

    private func broadcastSync(action: ZenSyncSnapshot.Action) {
        guard !isApplyingRemoteSync else { return }

        let snapshot = ZenSyncSnapshot(
            sessionID: currentSessionID,
            action: action,
            origin: .phone,
            durationMinutes: selectedDurationMinutes,
            accumulatedSeconds: accumulatedTime,
            resumeTimestamp: isRunning ? lastResumeDate?.timeIntervalSince1970 : nil,
            sessionStartTimestamp: sessionStartDate?.timeIntervalSince1970,
            sentAt: Date().timeIntervalSince1970
        )
        ZenSyncManager.shared.push(snapshot)
    }

    private func applyRemoteSnapshot(_ snapshot: ZenSyncSnapshot) {
        isApplyingRemoteSync = true
        defer { isApplyingRemoteSync = false }

        currentSessionID = snapshot.sessionID
        selectedDurationMinutes = snapshot.durationMinutes

        switch snapshot.action {
        case .startOrResume:
            let now = Date()
            let liveElapsed = snapshot.resolvedElapsedSeconds(at: now)
            guard liveElapsed < totalSeconds else { return }

            let wasFresh = (liveElapsed < 2.5 && lastChimedMinute == -1)
            sessionStartDate = snapshot.sessionStartTimestamp.map { Date(timeIntervalSince1970: $0) } ?? now
            accumulatedTime = snapshot.accumulatedSeconds
            lastResumeDate = snapshot.resumeTimestamp.map { Date(timeIntervalSince1970: $0) } ?? now
            elapsedSeconds = liveElapsed
            lastChimedMinute = wasFresh ? -1 : ((Int(liveElapsed) / 60) / 5) * 5

            start()

        case .pause:
            if isRunning {
                pause()
            }
            accumulatedTime = snapshot.accumulatedSeconds
            elapsedSeconds = snapshot.accumulatedSeconds
            persistSessionState()
            LiveActivityManager.shared.pause(
                totalMinutes: selectedDurationMinutes,
                elapsedSeconds: accumulatedTime
            )

        case .reset:
            reset()

        case .complete:
            if isRunning || elapsedSeconds < totalSeconds {
                elapsedSeconds = totalSeconds
                completeSession()
            }
        }
    }

    private func triggerGongSequence(count: Int, stopKeepAliveAfter: Bool = false) {
        queuedGongSequences.append((count, stopKeepAliveAfter))
        playNextQueuedGongSequence()
    }

    private func playNextQueuedGongSequence() {
        guard !isPlayingGongSequence, !queuedGongSequences.isEmpty else { return }
        isPlayingGongSequence = true
        let item = queuedGongSequences.removeFirst()

        let task = Task { @MainActor in
            let haptic = UIImpactFeedbackGenerator(style: .soft)
            haptic.prepare()

            for index in 0..<item.count {
                if index > 0 {
                    try? await Task.sleep(nanoseconds: 2_850_000_000)
                }
                if Task.isCancelled { return }
                GongAudioEngine.shared.playSingleGong()
                haptic.impactOccurred()
                rippleTriggerID = UUID()
            }

            if item.stopKeepAliveAfter {
                try? await Task.sleep(nanoseconds: 6_500_000_000)
                if !self.isRunning {
                    GongAudioEngine.shared.stopKeepAlive()
                }
            }

            self.isPlayingGongSequence = false
            if !Task.isCancelled {
                self.playNextQueuedGongSequence()
            }
        }
        strikeTasks.append(task)
    }

    private func cancelPendingStrikes() {
        strikeTasks.forEach { $0.cancel() }
        strikeTasks.removeAll()
        queuedGongSequences.removeAll()
        isPlayingGongSequence = false
    }
}

// MARK: - Expanding Golden Ripple View
struct GongRippleOverlay: View {
    let triggerID: UUID?
    @State private var animate = false

    var body: some View {
        ZStack {
            if triggerID != nil {
                Circle()
                    .stroke(Color(red: 0.85, green: 0.68, blue: 0.35).opacity(animate ? 0.0 : 0.65), lineWidth: 2.5)
                    .frame(width: 260, height: 260)
                    .scaleEffect(animate ? 1.48 : 0.95)
            }
        }
        .onChange(of: triggerID) { _, _ in
            animate = false
            withAnimation(.easeOut(duration: 2.4)) {
                animate = true
            }
        }
    }
}

// MARK: - Main Zen Meditation UI
struct ContentView: View {
    @ObservedObject private var vm = MeditationTimerViewModel.shared
    private let durations = [15, 30, 45, 60]
    private let gold = Color(red: 0.84, green: 0.67, blue: 0.36)
    private let warmBgTop = Color(red: 0.07, green: 0.06, blue: 0.05)
    private let warmBgBottom = Color(red: 0.12, green: 0.10, blue: 0.08)

    var body: some View {
        ZStack {
            LinearGradient(colors: [warmBgTop, warmBgBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 28) {
                VStack(spacing: 6) {
                    Text("ZEN GONG")
                        .font(.system(size: 14, weight: .semibold, design: .serif))
                        .tracking(4)
                        .foregroundStyle(gold)

                    Text(vm.statusLabel)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.top, 12)

                Picker("Duration", selection: $vm.selectedDurationMinutes) {
                    ForEach(durations, id: \.self) { mins in
                        Text("\(mins)m").tag(mins)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(vm.isRunning || vm.elapsedSeconds > 0)
                .padding(.horizontal, 28)

                Spacer()

                ZStack {
                    GongRippleOverlay(triggerID: vm.rippleTriggerID)

                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 8)
                        .frame(width: 260, height: 260)

                    Circle()
                        .trim(from: 0, to: vm.progress)
                        .stroke(
                            AngularGradient(colors: [gold.opacity(0.5), gold], center: .center),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round)
                        )
                        .frame(width: 260, height: 260)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: vm.progress)

                    milestoneMarkers

                    VStack(spacing: 6) {
                        Text(vm.formattedTime)
                            .font(.system(size: 54, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)

                        Text(vm.showRemaining ? "REMAINING (TAP)" : "ELAPSED (TAP)")
                            .font(.system(size: 10, weight: .medium))
                            .tracking(2)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        vm.showRemaining.toggle()
                    }
                }

                HStack(spacing: 18) {
                    Label("5m: 1x", systemImage: "circle.fill")
                    Label("15/30/45m: 2x", systemImage: "record.circle")
                    Label("0 & \(vm.selectedDurationMinutes)m: 3x", systemImage: "sparkles")
                }
                .font(.caption2)
                .foregroundStyle(gold.opacity(0.85))

                Spacer()

                HStack(spacing: 24) {
                    Button(action: { vm.reset() }) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 54, height: 54)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .disabled(vm.elapsedSeconds == 0 && !vm.isRunning)
                    .opacity(vm.elapsedSeconds == 0 && !vm.isRunning ? 0.35 : 1)

                    Button(action: { vm.toggleStartPause() }) {
                        Image(systemName: vm.isRunning ? "pause.fill" : "play.fill")
                            .font(.title)
                            .foregroundStyle(.black)
                            .frame(width: 78, height: 78)
                            .background(gold)
                            .clipShape(Circle())
                            .shadow(color: gold.opacity(0.35), radius: 14)
                    }

                    Button(action: { vm.previewGong() }) {
                        Image(systemName: "bell.and.waves.left.and.right")
                            .font(.title3)
                            .foregroundStyle(gold)
                            .frame(width: 54, height: 54)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                }

                VStack(spacing: 10) {
                    Toggle("Keep Screen Awake", isOn: $vm.keepScreenAwake)
                        .onChange(of: vm.keepScreenAwake) { _, newValue in
                            if vm.isRunning {
                                UIApplication.shared.isIdleTimerDisabled = newValue
                            }
                        }

                    Toggle("Save Mindful Minutes to Apple Health", isOn: $vm.logToHealthKit)
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .tint(gold)
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var milestoneMarkers: some View {
        let stepCount = max(1, vm.selectedDurationMinutes / 5)
        return ZStack {
            ForEach(1...stepCount, id: \.self) { step in
                let minute = step * 5
                let angle = Double(minute) / Double(vm.selectedDurationMinutes) * 360.0 - 90.0
                let gongs = vm.gongCount(forMinute: minute)

                Circle()
                    .fill(gongs >= 2 ? gold : Color.white.opacity(0.4))
                    .frame(width: gongs == 3 ? 9 : (gongs == 2 ? 7 : 4),
                           height: gongs == 3 ? 9 : (gongs == 2 ? 7 : 4))
                    .offset(x: 130)
                    .rotationEffect(.degrees(angle))
            }
        }
    }
}
