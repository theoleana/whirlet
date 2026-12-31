import CoreGraphics
import Vision

/// The corners of some words, in fractions of the picture from the bottom left. Not always level: photos are taken askew.
public struct Corners: Codable, Equatable, Sendable {
    public var bottomLeft, bottomRight, topLeft, topRight: CGPoint

    /// The upright box around them.
    public var box: CGRect {
        let xs = [bottomLeft.x, bottomRight.x, topLeft.x, topRight.x], ys = [bottomLeft.y, bottomRight.y, topLeft.y, topRight.y]
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    init(_ found: VNRectangleObservation) {
        (bottomLeft, bottomRight, topLeft, topRight) = (found.bottomLeft, found.bottomRight, found.topLeft, found.topRight)
    }
}

/// A line of text found in a picture. macOS's own results can't be handed from one program to another, so this has all that is needed of them.
public struct TextLine: Codable, Equatable, Sendable {
    public let text: String
    public let confidence: Float
    public let corners: Corners
    /// Of each character. Spaces have none.
    private let characters: [Corners?]

    init?(_ found: VNRecognizedTextObservation) {
        guard let best = found.topCandidates(1).first else { return nil }
        let text = best.string
        (self.text, confidence, corners) = (text, best.confidence, Corners(found))
        characters = text.indices.map { place in
            guard !text[place].isWhitespace else { return nil }
            return (try? best.boundingBox(for: place..<text.index(after: place))).flatMap { $0 }.map(Corners.init)
        }
    }

    /// The upright box around every character of a part of `text`. For covering: in Arabic and Hebrew, and numbers among them, the first
    /// and the last character needn't stand at the ends. Nil if it has only spaces, or macOS doesn't say.
    public func box(of range: Range<String.Index>) -> CGRect? {
        zip(text.indices, characters).filter { range.contains($0.0) }.compactMap { $0.1?.box }.reduce(nil) { $0?.union($1) ?? $1 }
    }

    /// Where a part of `text` is, from its first character to its last. Nil if it has only spaces, or macOS doesn't say.
    public func corners(of range: Range<String.Index>) -> Corners? {
        let places = zip(text.indices, characters).filter { range.contains($0.0) }.compactMap(\.1)
        guard var all = places.first, let last = places.last else { return nil }
        (all.bottomRight, all.topRight) = (last.bottomRight, last.topRight)
        return all
    }
}
