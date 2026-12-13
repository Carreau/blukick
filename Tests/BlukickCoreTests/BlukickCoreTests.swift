import Foundation
import Testing
@testable import BlukickCore

/// In-memory storage, so tests never write preference files.
private final class Storage {
    var data: Data?
}

private func history(_ storage: Storage = Storage(), clock: Clock? = nil) -> History {
    History(load: { storage.data }, store: { storage.data = $0 }, now: { clock?.now ?? Date() })
}

/// A clock the test can move forward.
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@Suite struct HistoryTests {
    @Test func startsEmpty() {
        #expect(history().recent().isEmpty)
    }

    @Test func recordsEventsOldestFirst() {
        let clock = Clock()
        let history = history(clock: clock)
        history.add(device: "A", outcome: .disconnected(attempts: 1))
        clock.advance(60)
        history.add(device: "B", outcome: .allowed)
        #expect(history.recent().map(\.device) == ["A", "B"])
        #expect(history.recent().last?.outcome == .allowed)
    }

    @Test func dropsEventsOlderThan24Hours() {
        let clock = Clock()
        let history = history(clock: clock)
        history.add(device: "old", outcome: .manual)
        clock.advance(History.window - 1)
        history.add(device: "new", outcome: .manual)
        #expect(history.recent().count == 2)
        clock.advance(2)
        #expect(history.recent().map(\.device) == ["new"])
    }

    @Test func persistsAcrossInstances() {
        let storage = Storage()
        history(storage).add(device: "A", outcome: .connectFailed(code: "0xe00002bc"))
        #expect(history(storage).recent().first?.outcome == .connectFailed(code: "0xe00002bc"))
    }

    @Test func capsTheNumberOfEvents() {
        let clock = Clock()
        let history = history(clock: clock)
        for i in 0..<(History.maxEvents + 10) {
            history.add(device: "d\(i)", outcome: .manual)
        }
        let events = history.recent()
        #expect(events.count == History.maxEvents)
        #expect(events.last?.device == "d\(History.maxEvents + 9)")
    }

    @Test func ignoresCorruptStoredData() {
        let storage = Storage()
        storage.data = Data("not json".utf8)
        #expect(history(storage).recent().isEmpty)
    }
}

@Suite struct OutcomeTests {
    @Test(arguments: [
        (History.Outcome.disconnected(attempts: 1), "✓", "disconnected"),
        (.disconnected(attempts: 2), "✓", "disconnected after 2 tries"),
        (.failed(attempts: 3, code: nil), "✗", "still connected after 3 tries"),
        (.failed(attempts: 3, code: "0xe00002bc"), "✗", "still connected after 3 tries (0xe00002bc)"),
        (.allowed, "–", "allowed (paused)"),
        (.manual, "–", "connected on request"),
        (.connectFailed(code: "0xe00002cd"), "✗", "could not connect (0xe00002cd)"),
    ])
    func symbolAndText(outcome: History.Outcome, symbol: String, text: String) {
        #expect(outcome.symbol == symbol)
        #expect(outcome.text == text)
    }

    @Test func menuLineSaysYesterdayForOtherDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        time.timeZone = calendar.timeZone

        let now = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
        let earlier = History.Event(date: now.addingTimeInterval(-3600), device: "Headset", outcome: .manual)
        let lastNight = History.Event(date: now.addingTimeInterval(-10 * 3600), device: "Headset",
                                      outcome: .disconnected(attempts: 1))

        #expect(earlier.menuLine(now: now, calendar: calendar, time: time)
                == "–  07:00  Headset: connected on request")
        #expect(lastNight.menuLine(now: now, calendar: calendar, time: time)
                == "✓  yesterday 22:00  Headset: disconnected")
    }
}

@Suite struct KickPolicyTests {
    @Test func doneOnceTheDeviceDropped() {
        #expect(KickPolicy.next(stillConnected: false, stillGuarded: true, attempt: 2, lastCode: nil)
                == .done(.disconnected(attempts: 2)))
    }

    @Test func stopsWhenNoLongerGuarded() {
        #expect(KickPolicy.next(stillConnected: true, stillGuarded: false, attempt: 1, lastCode: nil)
                == .done(.allowed))
    }

    @Test func retriesUntilTheLimit() {
        for attempt in 1..<KickPolicy.maxAttempts {
            #expect(KickPolicy.next(stillConnected: true, stillGuarded: true, attempt: attempt, lastCode: nil)
                    == .retry)
        }
        #expect(KickPolicy.next(stillConnected: true, stillGuarded: true,
                                attempt: KickPolicy.maxAttempts, lastCode: "0xe00002bc")
                == .done(.failed(attempts: KickPolicy.maxAttempts, code: "0xe00002bc")))
    }
}

@Suite struct FormattingTests {
    @Test func normalizesIOBluetoothAddresses() {
        #expect(normalizeAddress("4c-87-5d-50-1b-0b") == "4C:87:5D:50:1B:0B")
        #expect(normalizeAddress("AA:BB:CC:DD:EE:FF") == "AA:BB:CC:DD:EE:FF")
    }

    @Test func formatsIOReturnCodes() {
        #expect(hexCode(0) == "0x00000000")
        #expect(hexCode(Int32(bitPattern: 0xe00002bc)) == "0xe00002bc")
    }
}
