/// Decides when the wheel opens and closes, from plain facts about the mouse and keyboard.
/// Only a file drag puts files on the system's drag clipboard *after* the button goes down;
/// window drags don't touch it and text drags put no files there.
public struct DragTracker {
    public enum Action: Equatable { case none, open, close }

    private enum State { case idle, watching, wheelOpen, finished }
    private var state = State.idle
    private var baseline: Int
    /// Shift was already down for something else, such as the shortcut that opened the wheel. It has to come up first.
    private var ignoresShift = false
    public var isWheelOpen: Bool { state == .wheelOpen }

    public init(changeCount: Int) { baseline = changeCount }

    /// `shift` if it is down already and doesn't count until it was let go.
    public mutating func mouseDown(changeCount: Int, shift: Bool = false) {
        baseline = changeCount
        ignoresShift = shift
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
        if state == .idle { (state, ignoresShift) = (.watching, false) }  // The mouse-down event was missed.
        if !shift { ignoresShift = false }

        switch state {
        case .watching where changeCount != baseline && hasFiles():
            if escape { state = .finished; return .none }
            if shift, !ignoresShift { state = .wheelOpen; return .open }
            return .none
        case .wheelOpen where escape:
            state = .finished
            return .close
        default:
            return .none
        }
    }
}
