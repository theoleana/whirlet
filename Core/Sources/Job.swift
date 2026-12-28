import Foundation

/// One drop being worked on. Converters save through it, run tools through it, and stop when it is cancelled.
public final class Job {
    private let lock = NSLock()
    private var cancelled = false
    private var stopActions: [UUID: () -> Void] = [:]

    private let secret: Secret?

    /// `password` is the user's answer to the converter's `input` request.
    public init(password: Secret? = nil) { secret = password }

    /// The password the user typed. Only for converters that declare `input`.
    public func password() throws -> Secret {
        guard let secret else { throw ConversionError.noPassword }
        return secret
    }

    public var isCancelled: Bool { lock.withLock { cancelled } }

    /// Stops running tools. Converters with long loops should also check `isCancelled`.
    public func cancel() {
        let actions = lock.withLock { () -> [() -> Void] in
            cancelled = true
            return Array(stopActions.values)
        }
        actions.forEach { $0() }
    }

    /// Runs `body`; if the job is cancelled meanwhile (or already was), `stop` is called.
    func whileCancellable<T>(stop: @escaping () -> Void, _ body: () throws -> T) rethrows -> T {
        let id = UUID()
        let already = lock.withLock { () -> Bool in
            stopActions[id] = stop
            return cancelled
        }
        defer { lock.withLock { stopActions[id] = nil } }
        if already { stop() }
        return try body()
    }
}
