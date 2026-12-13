import Foundation

/// Connections of guarded devices and what happened to them, kept for 24 hours
/// in UserDefaults so the list survives a relaunch.
public final class History {
    public enum Outcome: Codable, Equatable {
        case disconnected(attempts: Int)
        case failed(attempts: Int, code: String?)
        case allowed  // connected while paused (or unticked during the attempt)
        case manual   // connected from Blukick's "Connect Now"
        case connectFailed(code: String)

        public var symbol: String {
            switch self {
            case .disconnected: return "✓"
            case .failed, .connectFailed: return "✗"
            case .allowed, .manual: return "–"
            }
        }

        public var text: String {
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

    public struct Event: Codable, Equatable {
        public let date: Date
        public let device: String
        public let outcome: Outcome

        public init(date: Date, device: String, outcome: Outcome) {
            self.date = date
            self.device = device
            self.outcome = outcome
        }

        /// The read-only menu line, e.g. "✓  yesterday 18:12  Headset: disconnected".
        public func menuLine(now: Date, calendar: Calendar = .current, time: DateFormatter) -> String {
            let day = calendar.isDate(date, inSameDayAs: now) ? "" : "yesterday "
            return "\(outcome.symbol)  \(day)\(time.string(from: date))  \(device): \(outcome.text)"
        }
    }

    public static let window: TimeInterval = 24 * 3600
    public static let maxEvents = 500
    private static let key = "history"

    private let load: () -> Data?
    private let store: (Data?) -> Void
    private let now: () -> Date

    /// Stores the history in `defaults` (the app's preferences by default).
    public convenience init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.init(load: { defaults.data(forKey: History.key) },
                  store: { defaults.set($0, forKey: History.key) },
                  now: now)
    }

    /// Stores the encoded history wherever the closures say (tests keep it in memory).
    public init(load: @escaping () -> Data?, store: @escaping (Data?) -> Void,
                now: @escaping () -> Date = Date.init) {
        self.load = load
        self.store = store
        self.now = now
    }

    public func add(device: String, outcome: Outcome) {
        var events = recent()
        events.append(Event(date: now(), device: device, outcome: outcome))
        save(Array(events.suffix(Self.maxEvents)))
    }

    /// Events from the last 24 hours, oldest first.
    public func recent() -> [Event] {
        guard let data = load(),
              let events = try? JSONDecoder().decode([Event].self, from: data) else { return [] }
        let cutoff = now().addingTimeInterval(-Self.window)
        return events.filter { $0.date >= cutoff }
    }

    private func save(_ events: [Event]) {
        store(try? JSONEncoder().encode(events))
    }
}
