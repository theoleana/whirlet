import CoreGraphics
import Foundation

/// The part of a photo or video that is kept, and how far it is turned.
///
/// First the picture is turned by quarters. Then it is straightened: turned a little around its middle, while the frame stays level.
public struct PictureCrop: Equatable, Sendable {
    /// Clockwise: 0, 90, 180 or 270.
    public let turn: Int
    /// Degrees clockwise on top of `turn`, from -45 to 45.
    public let angle: Double
    /// The frame, in fractions of the picture after `turn`, measured from its top left corner. With an angle it may reach
    /// outside 0 to 1, because the corners of a turned picture do too, but it never leaves the picture.
    public let rect: CGRect

    public static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    public static let angles = -45.0...45.0

    public init(turn: Int = 0, angle: Double = 0, rect: CGRect = PictureCrop.whole) {
        self.turn = turn
        self.angle = angle
        self.rect = rect
    }

    /// The size of the picture after `turn`.
    public func turned(_ size: CGSize) -> CGSize { turn % 180 == 0 ? size : CGSize(width: size.height, height: size.width) }

    /// The frame in pixels of the picture after `turn`, from its top left corner. `size` is the original's, as people see it.
    public func frame(in size: CGSize) -> CGRect {
        let s = turned(size)
        return CGRect(x: rect.minX * s.width, y: rect.minY * s.height, width: rect.width * s.width, height: rect.height * s.height)
    }

    /// The width and height of the result.
    public func pixels(of size: CGSize) -> (width: Int, height: Int) {
        let frame = frame(in: size)
        return (max(1, Int(frame.width.rounded())), max(1, Int(frame.height.rounded())))
    }

    /// True if the result would be the same as the original.
    public func changesNothing(in size: CGSize) -> Bool {
        guard turn == 0, angle == 0 else { return false }
        let (width, height) = pixels(of: size)
        return width >= Int(size.width.rounded()) && height >= Int(size.height.rounded())
    }

    /// What is wrong with it, or nil. Leave out `size` if it isn't known.
    public func problem(in size: CGSize? = nil) -> String? {
        guard [0, 90, 180, 270].contains(turn) else { return "it can't be turned by \(turn)" }
        guard Self.angles.contains(angle) else { return "it can't be straightened by \(angle)" }
        guard [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite), rect.width > 0, rect.height > 0 else { return "the frame is empty" }
        guard let size else { return nil }
        // Half a pixel, because fractions are never exact.
        return CropGeometry(size: turned(size), angle: angle).contains(frame(in: size), tolerance: 0.5) ? nil : "the frame isn't inside the picture"
    }
}

/// Keeps a level frame inside a picture that is turned around its middle. All in the same unit, from the picture's top left corner before it is straightened.
public struct CropGeometry: Equatable, Sendable {
    public let size: CGSize
    /// Degrees clockwise.
    public let angle: Double

    public init(size: CGSize, angle: Double) {
        self.size = size
        self.angle = angle
    }

    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    private var c: Double { angle == 0 ? 1 : cos(angle * .pi / 180) }
    private var s: Double { angle == 0 ? 0 : sin(angle * .pi / 180) }

    /// Where a point of the frame lies on the picture itself, counted from its middle.
    private func onPicture(_ p: CGPoint) -> CGPoint {
        let x = p.x - middle.x, y = p.y - middle.y
        return CGPoint(x: x * c + y * s, y: y * c - x * s)
    }

    private func offPicture(_ q: CGPoint) -> CGPoint { CGPoint(x: middle.x + q.x * c - q.y * s, y: middle.y + q.x * s + q.y * c) }

    /// Half the room a frame of this size needs along each side of the picture.
    private func reach(_ size: CGSize) -> CGSize {
        let a = size.width / 2, b = size.height / 2
        return CGSize(width: a * abs(c) + b * abs(s), height: a * abs(s) + b * abs(c))
    }

    public func contains(_ rect: CGRect, tolerance: Double = 0.001) -> Bool {
        let at = onPicture(CGPoint(x: rect.midX, y: rect.midY)), reach = reach(rect.size)
        return abs(at.x) + reach.width <= size.width / 2 + tolerance && abs(at.y) + reach.height <= size.height / 2 + tolerance
    }

    /// True if a frame of this size has no room to move.
    public func isFilled(by rect: CGRect) -> Bool {
        let need = reach(rect.size)
        return size.width / 2 - need.width < 0.5 && size.height / 2 - need.height < 0.5
    }

    /// As far from one frame, which must be inside, towards another as the picture reaches.
    public func reached(from inside: CGRect, to wanted: CGRect) -> CGRect {
        func between(_ t: Double) -> CGRect {
            CGRect(x: inside.minX + (wanted.minX - inside.minX) * t, y: inside.minY + (wanted.minY - inside.minY) * t, width: inside.width + (wanted.width - inside.width) * t, height: inside.height + (wanted.height - inside.height) * t)
        }
        if contains(wanted) { return wanted }
        // The picture has no dents, so there is exactly one place where the frame starts to stick out.
        var low = 0.0, high = 1.0
        for _ in 0..<40 { let half = (low + high) / 2; if contains(between(half)) { low = half } else { high = half } }
        return between(low)
    }

    /// The nearest place inside the picture. The frame keeps its shape, and gets smaller only if there is no room for it anywhere.
    public func placed(_ rect: CGRect) -> CGRect {
        var frame = rect.size, need = reach(frame)
        let scale = min(1, size.width / 2 / need.width, size.height / 2 / need.height)
        frame = CGSize(width: frame.width * scale, height: frame.height * scale)
        need = CGSize(width: need.width * scale, height: need.height * scale)
        let at = onPicture(CGPoint(x: rect.midX, y: rect.midY)), roomX = max(0, size.width / 2 - need.width), roomY = max(0, size.height / 2 - need.height)
        let center = offPicture(CGPoint(x: min(max(at.x, -roomX), roomX), y: min(max(at.y, -roomY), roomY)))
        return CGRect(x: center.x - frame.width / 2, y: center.y - frame.height / 2, width: frame.width, height: frame.height)
    }

    /// The largest frame of a shape (width divided by height) around a point, or nearby if there is little room. Nil is the picture's own shape.
    public func largest(shape: Double? = nil, around center: CGPoint? = nil) -> CGRect {
        let shape = shape ?? size.width / size.height, center = center ?? middle, far = max(size.width, size.height) * 2
        let wide = CGSize(width: far * max(shape, 1), height: far * max(shape, 1) / shape)
        return placed(CGRect(x: center.x - wide.width / 2, y: center.y - wide.height / 2, width: wide.width, height: wide.height))
    }

    /// The frame from a corner that stays where it is towards another one, as far as the picture reaches.
    ///
    /// With a `shape` it keeps that. `smallest` is the least width and height, unless there is less room. `fixed` must be on the picture.
    public func dragged(from fixed: CGPoint, to moved: CGPoint, shape: Double?, smallest: Double) -> CGRect {
        let right = moved.x >= fixed.x ? 1.0 : -1.0, down = moved.y >= fixed.y ? 1.0 : -1.0
        var width = max(abs(moved.x - fixed.x), smallest), height = max(abs(moved.y - fixed.y), smallest)
        if let shape { if width / height > shape { height = width / shape } else { width = height * shape } }
        func frame(_ w: Double, _ h: Double) -> CGRect { CGRect(x: right > 0 ? fixed.x : fixed.x - w, y: down > 0 ? fixed.y : fixed.y - h, width: w, height: h) }
        let least = shape.map { CGSize(width: smallest * max($0, 1), height: smallest * max($0, 1) / $0) } ?? CGSize(width: smallest, height: smallest)
        /// Right at the edge there may be no room in that direction.
        func usable(_ r: CGRect) -> CGRect { r.width < least.width - 0.001 || r.height < least.height - 0.001 ? placed(frame(least.width, least.height)) : r }
        if shape == nil, angle == 0 {  // Each side stops by itself, so the frame slides along the edge.
            width = min(width, right > 0 ? size.width - fixed.x : fixed.x)
            height = min(height, down > 0 ? size.height - fixed.y : fixed.y)
            return usable(frame(max(width, 0), max(height, 0)))
        }
        let start = contains(frame(least.width, least.height)) ? least : .zero
        return usable(reached(from: frame(start.width, start.height), to: frame(width, height)))
    }
}

public struct CropQuestion: Sendable {
    public let file: URL
    /// In pixels, as people see the picture.
    public let size: CGSize
    /// In seconds, or nil for a photo.
    public let length: Double?
    /// The upright picture at a number of seconds, at most `side` pixels long. Slow, so never on the main thread.
    public let picture: @Sendable (_ seconds: Double, _ side: Int) throws -> CGImage
}

extension InputRequest {
    /// Shows a photo or a moment of a video, to choose which part to keep and to turn it. `job.crop()` has the answer.
    ///
    /// `size` is the picture's as people see it, in pixels. For a video give its `length` in seconds, so that people can look at other moments.
    /// `picture` is called in the background. Refuse damaged files in `input(for:)`, before the window opens.
    public static func crop(of file: URL, title: String = "Crop", hint: String? = nil, size: CGSize, length: Double? = nil, button: String = "Crop",
                            picture: @escaping @Sendable (_ seconds: Double, _ side: Int) throws -> CGImage) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, crop: CropQuestion(file: file, size: size, length: length, picture: picture))
    }
}

extension ConversionError {
    public static let noCrop = ConversionError("it needs to know which part to keep")
}
