import CoreGraphics
import Foundation

/// Presence gate uses only event ages. No event tap, key code, text, pointer location or event history.
struct PresenceGate {
    static let grace = 3.0
    private(set) var idleSince: Double?
    private(set) var missingSince: Double?
    private(set) var opened = false
    private(set) var multiple = false
    private var hits = 0

    static func inputAge() -> Double {
        let types: [CGEventType] = [.keyDown, .mouseMoved, .scrollWheel, .leftMouseDown, .rightMouseDown,
                                    .leftMouseDragged, .otherMouseDown, .rightMouseDragged]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .filter { $0.isFinite && $0 >= 0 }.min() ?? .infinity
    }

    mutating func standby(_ now: Double) {
        self = Self()
        idleSince = now
    }
    func shouldProbe(at now: Double, inputAge: Double) -> Bool {
        guard let idleSince, inputAge >= 0, inputAge.isFinite else { return false }
        return now - inputAge > idleSince && now - idleSince >= 0.65
    }
    mutating func begin(_ now: Double) {
        self = Self()
        missingSince = now
    }
    mutating func detect(_ count: Int, now: Double) {
        multiple = count > 1
        if count == 1 {
            hits += 1
            if hits >= 2 {
                opened = true
                missingSince = nil
            }
        } else {
            hits = 0
            missingSince = missingSince ?? now
        }
    }
    mutating func sample(_ capture: Capture, now: Double) {
        switch capture {
        case .unavailable(.absent): detect(0, now: now)
        case .unavailable(.multiple): detect(2, now: now)
        case .unavailable(.waiting), .unavailable(.failed): break
        default:
            hits = 2
            opened = true
            multiple = false
            missingSince = nil
        }
    }
    func shouldClose(at now: Double) -> Bool {
        guard let missingSince else { return false }
        return now - missingSince >= Self.grace
    }
}
