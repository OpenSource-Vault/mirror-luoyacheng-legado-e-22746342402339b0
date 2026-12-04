// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct RatePolicy: Equatable, Sendable {
    public let count: Int
    public let milliseconds: Int
    public init?(rule: String?) {
        let value = (rule ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 1, let ms = Int(parts[0]), ms > 0 {
            count = 1; milliseconds = ms
        } else if parts.count == 2, let n = Int(parts[0]), let ms = Int(parts[1]), n > 0, ms > 0 {
            count = n; milliseconds = ms
        } else { return nil }
    }
}

/// Fixed access window, matching the Android count/millisecond convention.
public actor RateGate {
    private let clock = ContinuousClock()
    private let policy: RatePolicy?
    private var window: ContinuousClock.Instant?
    private var used = 0
    public init(policy: RatePolicy?) { self.policy = policy }
    public func acquire() async throws {
        guard let policy else { try Task.checkCancellation(); return }
        while true {
            try Task.checkCancellation()
            let now = clock.now
            let duration = Duration.milliseconds(policy.milliseconds)
            if window == nil || now >= window!.advanced(by: duration) {
                window = now; used = 0
            }
            if used < policy.count { used += 1; return }
            if let window { try await clock.sleep(until: window.advanced(by: duration)) }
        }
    }
}
