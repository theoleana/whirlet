import CoreGraphics

/// Shape of the wheel: a hub in the middle and equal segments around it, the first centred at the top, going clockwise.
public struct WheelGeometry {
    public enum Hit: Equatable {
        case segment(Int), hub, outside
        /// An option in the outer ring of the open group.
        case outer(Int)
    }

    public let segmentCount: Int
    public let hubRadius: CGFloat
    public let outerRadius: CGFloat

    public init(segmentCount: Int, hubRadius: CGFloat, outerRadius: CGFloat) {
        self.segmentCount = segmentCount
        self.hubRadius = hubRadius
        self.outerRadius = outerRadius
    }

    public var sweep: CGFloat { 2 * .pi / CGFloat(max(segmentCount, 1)) }

    /// `offset` is measured from the wheel's centre, y pointing up.
    public func hit(_ offset: CGPoint) -> Hit {
        let distance = hypot(offset.x, offset.y)
        if distance > outerRadius || segmentCount == 0 { return .outside }
        if distance < hubRadius { return .hub }
        return .segment(index(towards: offset))
    }

    /// The segment in a direction, whatever the distance.
    func index(towards offset: CGPoint) -> Int {
        var angle = atan2(offset.x, offset.y) + sweep / 2  // Clockwise from the top.
        if angle < 0 { angle += 2 * .pi }
        return Int(angle / sweep) % segmentCount
    }

    /// Middle of a segment in radians, counter-clockwise from the right, as drawing code expects.
    public func midAngle(of index: Int) -> CGFloat { .pi / 2 - CGFloat(index) * sweep }

    /// Centres `size` on `point`, then nudges it to stay inside `bounds`.
    public static func frame(size: CGSize, near point: CGPoint, inside bounds: CGRect) -> CGRect {
        let x = min(max(point.x - size.width / 2, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        let y = min(max(point.y - size.height / 2, bounds.minY), max(bounds.minY, bounds.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
