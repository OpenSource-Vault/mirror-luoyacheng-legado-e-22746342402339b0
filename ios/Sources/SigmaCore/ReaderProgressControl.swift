// SPDX-License-Identifier: GPL-3.0-only

/// UI indices are zero-based. A drag is provisional until a matching release.
/// Only a returned target should cause a turn or a persisted reading position.
public struct ReaderProgressControl: Sendable {
    public private(set) var index = 0
    public private(set) var count = 0
    public private(set) var dragging = false

    public init() {}

    public mutating func synchronize(index: Int, count: Int) {
        let total = max(0, count)
        let current = min(max(0, index), max(0, total - 1))
        if total != self.count || current != self.index { cancel() }
        self.index = current
        self.count = total
    }

    public mutating func begin() { dragging = count > 1 }
    public mutating func cancel() { dragging = false }

    public func preview(_ value: Double) -> Int {
        guard dragging, value.isFinite else { return index }
        if value >= Double(count - 1) { return count - 1 }
        return Int(max(0, value.rounded()))
    }

    public mutating func release(_ value: Double) -> Int? {
        let target = preview(value)
        cancel()
        guard target != index else { return nil }
        index = target
        return target
    }

    public mutating func adjust(forward: Bool) -> Int? {
        cancel()
        let target = index + (forward ? 1 : -1)
        guard (0..<count).contains(target) else { return nil }
        index = target
        return target
    }

    public func description(for value: Double) -> String {
        count == 0 ? "0 / 0" : "\(preview(value) + 1) / \(count)"
    }
}
