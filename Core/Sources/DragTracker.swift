/// Decides when the wheel opens and closes, from plain facts about the mouse and keyboard.
/// Only a file drag puts files on the system's drag clipboard *after* the button goes down;
/// window drags don't touch it and text drags put no files there.
public struct DragTracker {
    public enum Action: Equatable { case none, open, close }

    private enum State { case idle, watching, wheelOpen, finished }
    private var state = State.idle
    private var baseline: Int
    public var isWheelOpen: Bool { state == .wheelOpen }

    public init(changeCount: Int) { baseline = changeCount }

    public mutating func mouseDown(changeCount: Int) {
        baseline = changeCount
        state = .watching
    }

    public mutating func update(
        buttonDown: Bool, changeCount: Int, hasFiles: @autoclosure () -> Bool, shift: Bool, escape: Bool
    ) -> Action {
        guard buttonDown else {
            let wasOpen = state == .wheelOpen
            state = .idle
            baseline = changeCount
            return wasOpen ? .close : .none
        }
        if state == .idle { state = .watching }  // The mouse-down event was missed.

        switch state {
        case .watching where changeCount != baseline && hasFiles():
            if escape { state = .finished; return .none }
            if shift { state = .wheelOpen; return .open }
            return .none
        case .wheelOpen where escape:
            state = .finished
            return .close
        default:
            return .none
        }
    }
}
