import Foundation

/// Connections of guarded devices and what happened to them, kept for 24 hours
/// in UserDefaults so the list survives a relaunch.
final class History {
    enum Outcome: Codable {
        case disconnected(attempts: Int)
        case failed(attempts: Int, code: String?)
        case allowed  // connected while paused (or unticked during the attempt)
        case manual   // connected from Blukick's "Connect Now"
        case connectFailed(code: String)

        var symbol: String {
            switch self {
            case .disconnected: return "✓"
            case .failed, .connectFailed: return "✗"
            case .allowed, .manual: return "–"
            }
        }

        var text: String {
            switch self {
            case .disconnected(let n):
                return n == 1 ? "disconnected" : "disconnected after \(n) tries"
            case .failed(let n, let code):
                return "still connected after \(n) tries" + (code.map { " (\($0))" } ?? "")
            case .allowed:
                return "allowed (paused)"
            case .manual:
                return "connected on request"
            case .connectFailed(let code):
                return "could not connect (\(code))"
            }
        }
    }

    struct Event: Codable {
        let date: Date
        let device: String
        let outcome: Outcome
    }

    private static let key = "history"
    private static let window: TimeInterval = 24 * 3600
    private static let maxEvents = 500
    private let defaults = UserDefaults.standard

    func add(device: String, outcome: Outcome) {
        var events = recent()
        events.append(Event(date: Date(), device: device, outcome: outcome))
        save(Array(events.suffix(Self.maxEvents)))
    }

    /// Events from the last 24 hours, oldest first.
    func recent() -> [Event] {
        guard let data = defaults.data(forKey: Self.key),
              let events = try? JSONDecoder().decode([Event].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-Self.window)
        return events.filter { $0.date >= cutoff }
    }

    private func save(_ events: [Event]) {
        defaults.set(try? JSONEncoder().encode(events), forKey: Self.key)
    }
}
