import Foundation

/// Lets drops run side by side, except that no converter ever works on two at once: those wait in the order they came.
/// Use it from one thread, such as the main one.
public final class WorkLine {
    private var busy: Set<String> = []
    private var waiting: [(converters: Set<String>, start: () -> Void)] = []

    public init() {}

    /// Calls `start` as soon as all of these converters are free. Call `leave` with the same ones afterwards.
    public func enter(_ converters: Set<String>, start: @escaping () -> Void) {
        waiting.append((converters, start))
        advance()
    }

    public func leave(_ converters: Set<String>) {
        busy.subtract(converters)
        advance()
    }

    private func advance() {
        // What an earlier drop waits for stays reserved, or a stream of small ones could keep it waiting for ever.
        var taken = busy, starting: [() -> Void] = []
        waiting.removeAll { drop in
            defer { taken.formUnion(drop.converters) }
            guard taken.isDisjoint(with: drop.converters) else { return false }
            busy.formUnion(drop.converters)
            starting.append(drop.start)
            return true
        }
        starting.forEach { $0() }
    }
}
