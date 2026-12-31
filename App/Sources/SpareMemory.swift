import Foundation

/// What the app has finished with leaves gaps in its memory, which macOS leaves to it in case it needs them again. This hands them back.
/// It happens once things have been quiet for a moment, and costs a few milliseconds.
final class SpareMemory {
    private let queue = DispatchQueue(label: "spare memory", qos: .utility)
    private var planned: DispatchWorkItem?

    /// From the main thread. Asked again in the meantime, it waits anew.
    func handBack(after seconds: TimeInterval = 3) {
        planned?.cancel()
        let work = DispatchWorkItem { malloc_zone_pressure_relief(nil, 0) }
        planned = work
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
