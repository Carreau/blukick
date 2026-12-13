import Foundation

/// Normalizes an IOBluetooth address string ("4c-87-5d-50-1b-0b") to the form
/// stored in settings and shown in menus ("4C:87:5D:50:1B:0B").
public func normalizeAddress(_ raw: String) -> String {
    raw.uppercased().replacingOccurrences(of: "-", with: ":")
}

/// Formats an IOReturn code the way Apple documents them, e.g. "0xe00002bc".
public func hexCode(_ code: Int32) -> String {
    String(format: "0x%08x", UInt32(bitPattern: code))
}

/// What to do after a disconnect attempt, once the link has had time to drop.
public enum KickStep: Equatable {
    case retry
    case done(History.Outcome)
}

public enum KickPolicy {
    public static let maxAttempts = 3

    /// - Parameters:
    ///   - stillConnected: the device is still connected after the attempt.
    ///   - stillGuarded: the device should still be kept off (not paused, unticked, or in use).
    ///   - attempt: 1-based number of the attempt just made.
    ///   - lastCode: closeConnection's error code, or nil if it reported success.
    public static func next(stillConnected: Bool, stillGuarded: Bool, attempt: Int,
                            lastCode: String?, maxAttempts: Int = maxAttempts) -> KickStep {
        if !stillConnected { return .done(.disconnected(attempts: attempt)) }
        if !stillGuarded { return .done(.allowed) }
        if attempt < maxAttempts { return .retry }
        return .done(.failed(attempts: attempt, code: lastCode))
    }
}
