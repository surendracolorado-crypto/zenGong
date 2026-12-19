import Foundation
import WatchConnectivity

struct ZenSyncSnapshot: Codable, Sendable {
    enum Action: String, Codable, Sendable {
        case startOrResume
        case pause
        case reset
        case complete
    }

    enum Origin: String, Codable, Sendable {
        case phone
        case watch
    }

    let sessionID: String
    let action: Action
    let origin: Origin
    let durationMinutes: Int
    let accumulatedSeconds: TimeInterval
    let resumeTimestamp: TimeInterval?
    let sessionStartTimestamp: TimeInterval?
    let sentAt: TimeInterval

    func resolvedElapsedSeconds(at now: Date = .now) -> TimeInterval {
        let totalCap = TimeInterval(durationMinutes * 60)
        guard action == .startOrResume, let resumeTimestamp else {
            return min(totalCap, max(0, accumulatedSeconds))
        }
        let delta = max(0, now.timeIntervalSince1970 - resumeTimestamp)
        return min(totalCap, accumulatedSeconds + delta)
    }
}

final class ZenSyncManager: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = ZenSyncManager()

    private let contextKey = "zen_gong_snapshot_v1"
    private let lock = NSLock()
    private var lastAppliedTimestamp: TimeInterval = 0
    private var pendingContextData: Data?

    @MainActor var onSnapshotReceived: ((ZenSyncSnapshot) -> Void)?

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func push(_ snapshot: ZenSyncSnapshot) {
        guard WCSession.isSupported() else { return }
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }

        recordTimestamp(snapshot.sentAt)
        let session = WCSession.default

        guard session.activationState == .activated else {
            lock.withLock { pendingContextData = payload }
            return
        }

        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif

        try? session.updateApplicationContext([contextKey: payload])

        if session.isReachable {
            session.sendMessageData(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        guard activationState == .activated else { return }

        let queued: Data? = lock.withLock {
            defer { pendingContextData = nil }
            return pendingContextData
        }
        if let queued {
            #if os(iOS)
            if session.isPaired && session.isWatchAppInstalled {
                try? session.updateApplicationContext([contextKey: queued])
            }
            #else
            try? session.updateApplicationContext([contextKey: queued])
            #endif
        }

        if let existingData = session.receivedApplicationContext[contextKey] as? Data {
            deliverIfNewer(data: existingData)
        }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        deliverIfNewer(data: messageData)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[contextKey] as? Data else { return }
        deliverIfNewer(data: data)
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    #endif

    private func recordTimestamp(_ timestamp: TimeInterval) {
        lock.withLock {
            if timestamp > lastAppliedTimestamp {
                lastAppliedTimestamp = timestamp
            }
        }
    }

    private func deliverIfNewer(data: Data) {
        guard let snapshot = try? JSONDecoder().decode(ZenSyncSnapshot.self, from: data) else { return }

        let shouldApply: Bool = lock.withLock {
            guard snapshot.sentAt > lastAppliedTimestamp else { return false }
            lastAppliedTimestamp = snapshot.sentAt
            return true
        }
        guard shouldApply else { return }

        Task { @MainActor in
            self.onSnapshotReceived?(snapshot)
        }
    }
}
