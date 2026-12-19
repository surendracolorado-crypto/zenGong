import SwiftUI
import WatchKit
import WatchConnectivity
import HealthKit

@main
struct ZenGongWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchMeditationView()
        }
    }
}

@MainActor
final class WatchMeditationViewModel: NSObject, ObservableObject, @preconcurrency WKExtendedRuntimeSessionDelegate {
    @Published var selectedDurationMinutes: Int = 60
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isRunning: Bool = false
    @Published var showRemaining: Bool = true
    @Published var statusText: String = "Tap to Begin"
    @Published var rippleID: UUID? = nil

    private var timer: Timer?
    private var runtimeSession: WKExtendedRuntimeSession?
    private var accumulatedTime: TimeInterval = 0
    private var lastResumeDate: Date?
    private var sessionStartDate: Date?
    private var lastChimedMinute: Int = -1
    private var hapticTask: Task<Void, Never>?
    private let healthStore = HKHealthStore()

    private var currentSessionID: String = UUID().uuidString
    private var isApplyingRemoteSync: Bool = false
    private var isPhoneSyncedSession: Bool = false

    override init() {
        super.init()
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
        let seconds = showRemaining
            ? max(0, Int(ceil(totalSeconds - elapsedSeconds)))
            : Int(floor(elapsedSeconds))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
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
            isPhoneSyncedSession = false
        }
        if sessionStartDate == nil {
            sessionStartDate = Date()
            requestHealthKitIfAvailable()
        }

        startExtendedRuntimeSession()
        if !isApplyingRemoteSync || lastResumeDate == nil {
            lastResumeDate = Date()
        }
        isRunning = true

        if isFreshStart {
            lastChimedMinute = 0
            statusText = "Opening • 3x"
            playWristGongSequence(count: 3)
        } else {
            statusText = nextMilestoneLabel(forElapsed: elapsedSeconds)
        }

        timer?.invalidate()
        let sessionTimer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(sessionTimer, forMode: .common)
        timer = sessionTimer

        broadcastSync(action: .startOrResume)
    }

    func pause() {
        guard isRunning else { return }
        if let resume = lastResumeDate {
            accumulatedTime += Date().timeIntervalSince(resume)
        }
        lastResumeDate = nil
        isRunning = false
        timer?.invalidate()
        hapticTask?.cancel()
        stopExtendedRuntimeSession()
        statusText = "Paused"

        broadcastSync(action: .pause)
    }

    func reset() {
        timer?.invalidate()
        hapticTask?.cancel()
        stopExtendedRuntimeSession()

        if let start = sessionStartDate, elapsedSeconds >= 60 {
            saveMindfulMinutes(start: start, end: Date())
        }

        isRunning = false
        accumulatedTime = 0
        elapsedSeconds = 0
        lastResumeDate = nil
        sessionStartDate = nil
        lastChimedMinute = -1
        statusText = "Tap to Begin"

        broadcastSync(action: .reset)
        isPhoneSyncedSession = false
    }

    private func tick() {
        guard isRunning, let resume = lastResumeDate else { return }
        let current = accumulatedTime + Date().timeIntervalSince(resume)

        if current >= totalSeconds {
            elapsedSeconds = totalSeconds
            completeSession()
            return
        }

        elapsedSeconds = current
        let wholeMinute = Int(current) / 60
        let lastIntervalMinute = max(0, selectedDurationMinutes - 5)
        let dueMinute = min(lastIntervalMinute, (wholeMinute / 5) * 5)

        if dueMinute >= 5, dueMinute > lastChimedMinute {
            lastChimedMinute = dueMinute
            let count = gongCount(forMinute: dueMinute)
            if count > 0 {
                statusText = "\(dueMinute)m • \(count)x Gong"
                playWristGongSequence(count: count)
            }
        } else if wholeMinute > lastChimedMinute && lastChimedMinute >= 0 {
            statusText = nextMilestoneLabel(forElapsed: current)
        }
    }

    private func completeSession() {
        guard isRunning || elapsedSeconds >= totalSeconds else { return }
        isRunning = false
        timer?.invalidate()
        lastChimedMinute = selectedDurationMinutes
        statusText = "Complete • 3x"

        if let start = sessionStartDate {
            saveMindfulMinutes(start: start, end: Date())
        }
        sessionStartDate = nil

        playWristGongSequence(count: 3, invalidateSessionAfter: true)
        broadcastSync(action: .complete)
    }

    private func broadcastSync(action: ZenSyncSnapshot.Action) {
        guard !isApplyingRemoteSync else { return }

        if WCSession.isSupported() && WCSession.default.isReachable {
            isPhoneSyncedSession = true
        }

        let snapshot = ZenSyncSnapshot(
            sessionID: currentSessionID,
            action: action,
            origin: .watch,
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
        isPhoneSyncedSession = true
        selectedDurationMinutes = snapshot.durationMinutes

        switch snapshot.action {
        case .startOrResume:
            let now = Date()
            let liveElapsed = snapshot.resolvedElapsedSeconds(at: now)
            guard liveElapsed < totalSeconds else { return }

            let shouldPlayOpeningGongs = (liveElapsed < 3.0 && lastChimedMinute == -1)
            sessionStartDate = snapshot.sessionStartTimestamp.map { Date(timeIntervalSince1970: $0) } ?? now
            accumulatedTime = snapshot.accumulatedSeconds
            lastResumeDate = snapshot.resumeTimestamp.map { Date(timeIntervalSince1970: $0) } ?? now
            elapsedSeconds = liveElapsed
            lastChimedMinute = shouldPlayOpeningGongs ? -1 : ((Int(liveElapsed) / 60) / 5) * 5
            start()

        case .pause:
            if isRunning {
                pause()
            }
            accumulatedTime = snapshot.accumulatedSeconds
            elapsedSeconds = snapshot.accumulatedSeconds
            statusText = "Paused"

        case .reset:
            reset()
            isPhoneSyncedSession = false

        case .complete:
            if isRunning || elapsedSeconds < totalSeconds {
                elapsedSeconds = totalSeconds
                completeSession()
            }
        }
    }

    private func playWristGongSequence(count: Int, invalidateSessionAfter: Bool = false) {
        hapticTask?.cancel()
        hapticTask = Task { @MainActor in
            for strike in 0..<count {
                if strike > 0 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                if Task.isCancelled { return }
                WKInterfaceDevice.current().play(.notification)
                rippleID = UUID()
            }

            if invalidateSessionAfter {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                stopExtendedRuntimeSession()
            }
        }
    }

    private func nextMilestoneLabel(forElapsed elapsed: TimeInterval) -> String {
        let currentMin = Int(elapsed) / 60
        let nextMin = min(selectedDurationMinutes, ((currentMin / 5) + 1) * 5)
        let count = gongCount(forMinute: nextMin)
        return "Next \(nextMin)m (\(count)x)"
    }

    private func startExtendedRuntimeSession() {
        guard runtimeSession == nil || runtimeSession?.state == .invalid else { return }
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        runtimeSession = session
    }

    private func stopExtendedRuntimeSession() {
        if runtimeSession?.state == .running || runtimeSession?.state == .scheduled {
            runtimeSession?.invalidate()
        }
        runtimeSession = nil
    }

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        if isRunning && (totalSeconds - elapsedSeconds) <= 15 {
            elapsedSeconds = totalSeconds
            completeSession()
        } else {
            WKInterfaceDevice.current().play(.retry)
        }
    }

    func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: (any Error)?
    ) {}

    private func requestHealthKitIfAvailable() {
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return }
        healthStore.requestAuthorization(toShare: [type], read: []) { _, _ in }
    }

    private func saveMindfulMinutes(start: Date, end: Date) {
        guard !isPhoneSyncedSession else { return }
        guard HKHealthStore.isHealthDataAvailable(),
              end.timeIntervalSince(start) >= 60,
              let type = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return }
        let sample = HKCategorySample(type: type, value: 0, start: start, end: end)
        healthStore.save(sample) { _, _ in }
    }
}

struct WatchMeditationView: View {
    @StateObject private var vm = WatchMeditationViewModel()
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private let durations = [15, 30, 45, 60]
    private let gold = Color(red: 0.84, green: 0.67, blue: 0.36)

    var body: some View {
        GeometryReader { geo in
            let ringSize = min(geo.size.width, geo.size.height) * 0.78

            VStack(spacing: 6) {
                ZStack {
                    WatchRippleRing(triggerID: vm.rippleID, diameter: ringSize)

                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 6)
                        .frame(width: ringSize, height: ringSize)

                    Circle()
                        .trim(from: 0, to: vm.progress)
                        .stroke(
                            gold.opacity(isLuminanceReduced ? 0.55 : 1.0),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round)
                        )
                        .frame(width: ringSize, height: ringSize)
                        .rotationEffect(.degrees(-90))

                    milestoneDots(diameter: ringSize)

                    VStack(spacing: 2) {
                        Text(vm.formattedTime)
                            .font(.system(size: 28, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isLuminanceReduced ? .white.opacity(0.7) : .white)
                            .onTapGesture {
                                vm.showRemaining.toggle()
                            }

                        Text(vm.statusText)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(gold.opacity(isLuminanceReduced ? 0.5 : 0.9))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)

                if !isLuminanceReduced {
                    HStack(spacing: 10) {
                        if !vm.isRunning && vm.elapsedSeconds == 0 {
                            Button {
                                if let idx = durations.firstIndex(of: vm.selectedDurationMinutes) {
                                    vm.selectedDurationMinutes = durations[(idx + 1) % durations.count]
                                }
                            } label: {
                                Text("\(vm.selectedDurationMinutes)m")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(gold)
                            }
                            .buttonStyle(.bordered)
                            .tint(gold.opacity(0.25))
                        } else {
                            Button(action: { vm.reset() }) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                        }

                        Button(action: { vm.toggleStartPause() }) {
                            Image(systemName: vm.isRunning ? "pause.fill" : "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(gold)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        }
    }

    private func milestoneDots(diameter: CGFloat) -> some View {
        let steps = max(1, vm.selectedDurationMinutes / 5)
        let radius = diameter / 2.0
        return ZStack {
            ForEach(1...steps, id: \.self) { step in
                let minute = step * 5
                let angle = Double(minute) / Double(vm.selectedDurationMinutes) * 360.0 - 90.0
                let gongs = vm.gongCount(forMinute: minute)

                Circle()
                    .fill(gongs >= 2 ? gold : Color.white.opacity(0.35))
                    .frame(width: gongs >= 2 ? 5 : 2.5, height: gongs >= 2 ? 5 : 2.5)
                    .offset(x: radius)
                    .rotationEffect(.degrees(angle))
            }
        }
    }
}

struct WatchRippleRing: View {
    let triggerID: UUID?
    let diameter: CGFloat
    @State private var expand = false

    var body: some View {
        ZStack {
            if triggerID != nil {
                Circle()
                    .stroke(
                        Color(red: 0.84, green: 0.67, blue: 0.36).opacity(expand ? 0.0 : 0.7),
                        lineWidth: 2
                    )
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(expand ? 1.25 : 0.95)
            }
        }
        .onChange(of: triggerID) { _, _ in
            expand = false
            withAnimation(.easeOut(duration: 1.6)) {
                expand = true
            }
        }
    }
}
