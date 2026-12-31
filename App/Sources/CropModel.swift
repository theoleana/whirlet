import ConverterCore
import CoreGraphics
import Foundation

/// The shape a frame keeps while it is dragged.
enum CropShape: String, CaseIterable {
    case any = "Any shape", same = "Same as original", square = "Square", portrait = "Portrait 4:5", wide = "Wide 16:9", tall = "Tall 9:16"

    /// Width divided by height, or nil for any. `size` is the picture's, after turning.
    func ratio(_ size: CGSize) -> Double? {
        switch self {
        case .any: nil
        case .same: size.width / size.height
        case .square: 1
        case .portrait: 4.0 / 5
        case .wide: 16.0 / 9
        case .tall: 9.0 / 16
        }
    }
}

/// The frame and how the picture is turned, with Undo. Lengths are in pixels of the picture after its quarter turns, from its top left corner.
struct CropModel {
    struct State: Equatable {
        var turn = 0, angle = 0.0
        var shape = CropShape.any
        /// Where the user put the frame. Straightening may leave less room, but going back gives this again.
        var wish: CGRect
    }

    let original: CGSize
    private(set) var state: State
    private var past: [State] = [], future: [State] = []
    /// What to go back to after a drag that is still going on.
    private var before: State?

    init(_ size: CGSize) {
        original = size
        state = State(wish: CGRect(origin: .zero, size: size))
    }

    var size: CGSize { state.turn % 180 == 0 ? original : CGSize(width: original.height, height: original.width) }
    var geometry: CropGeometry { CropGeometry(size: size, angle: state.angle) }
    var ratio: Double? { state.shape.ratio(size) }
    var frame: CGRect { geometry.placed(state.wish) }
    /// The least width and height worth dragging to, for a picture of any size.
    var smallest: Double { min(16, size.width, size.height) }

    var crop: PictureCrop {
        let f = frame, isWhole = state.angle == 0 && f.width > size.width - 0.5 && f.height > size.height - 0.5
        return PictureCrop(turn: state.turn, angle: state.angle, rect: isWhole ? PictureCrop.whole : CGRect(x: f.minX / size.width, y: f.minY / size.height, width: f.width / size.width, height: f.height / size.height))
    }
    var isUnchanged: Bool { crop.changesNothing(in: original) }

    // MARK: Changes

    /// Everything between these two is one step for Undo.
    mutating func begin() { if before == nil { before = state } }

    mutating func end() {
        guard let old = before else { return }
        before = nil
        guard old != state else { return }
        past.append(old)
        future = []
    }

    private mutating func step(_ change: (inout CropModel) -> Void) {
        let isAlone = before == nil
        begin()
        change(&self)
        if isAlone { end() }
    }

    /// Clockwise, or the other way. The frame turns along, unless it has a shape of its own.
    mutating func turn(clockwise: Bool) {
        step { model in
            let old = model.size, w = model.state.wish
            model.state.turn = (model.state.turn + (clockwise ? 90 : 270)) % 360
            model.state.wish = clockwise ? CGRect(x: old.height - w.maxY, y: w.minX, width: w.height, height: w.width) : CGRect(x: w.minY, y: old.width - w.maxX, width: w.height, height: w.width)
            if let ratio = model.ratio, abs(model.state.wish.width / model.state.wish.height / ratio - 1) > 0.001 { model.reshape() }
        }
    }

    mutating func setAngle(_ angle: Double) {
        guard angle.isFinite else { return }
        step { $0.state.angle = min(max(angle, PictureCrop.angles.lowerBound), PictureCrop.angles.upperBound) }
    }

    mutating func setShape(_ shape: CropShape) {
        step { model in
            model.state.shape = shape
            if shape != .any { model.reshape() }
        }
    }

    /// The largest frame of the shape that still has the old one's middle.
    private mutating func reshape() {
        let old = frame
        state.wish = geometry.largest(shape: ratio, around: CGPoint(x: old.midX, y: old.midY))
    }

    mutating func setFrame(_ rect: CGRect) { step { $0.state.wish = $0.geometry.placed(rect) } }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    mutating func undo() {
        end()
        guard let old = past.popLast() else { return }
        future.append(state)
        state = old
    }

    mutating func redo() {
        end()
        guard let new = future.popLast() else { return }
        past.append(state)
        state = new
    }
}
