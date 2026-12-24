// V33 — waaróm werd de app actief? Een alarm, melding, Siri of het bedieningspaneel maakt hem alleen even inactief.
#if os(iOS)
import UIKit

@MainActor
final class ActivationTracker {
    static let shared = ActivationTracker()
    private var wasInBackground = true      // koude start = jij opende de app
    private var unlockedAt: Date?
    private var observer: NSObjectProtocol?
    private init() {
        observer = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ActivationTracker.shared.unlockedAt = Date() }
        }
    }
    func enteredBackground() { wasInBackground = true }
    /// Bij elke activering: mag dit een video van een ander apparaat overnemen?
    func activated(now: Date = Date()) -> Bool {
        defer { wasInBackground = false }
        return TakeoverRules.activationMayTakeOver(wasInBackground: wasInBackground, sinceUnlock: unlockedAt.map { now.timeIntervalSince($0) },
                                               sinceInterruption: PlaybackSessionController.lastInterruption.map { now.timeIntervalSince($0) })
    }
}
#endif
