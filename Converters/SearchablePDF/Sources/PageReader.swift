import ConverterCore
import CoreGraphics
import PDFKit
import Vision

/// A word and where its corners are, as fractions of the unturned page, from the bottom left.
struct Word {
    let text: String
    let bottomLeft: CGPoint, bottomRight: CGPoint, topLeft: CGPoint
    /// True for the last word of a line.
    let endsLine: Bool
}

/// Text recognition by macOS. It runs on this Mac and needs no connection.
enum PageReader {
    struct Picture {
        let image: CGImage
        /// Clockwise degrees that the page is turned when shown.
        let turn: Int
    }

    /// Draws a page without its rotation, at about 300 dots per inch.
    static func picture(of page: PDFPage) throws -> Picture {
        guard let source = page.pageRef else { throw ConversionError.damaged }
        let box = source.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { throw ConversionError.damaged }
        let longest = min(max(max(box.width, box.height) * 300 / 72, 2000), 4000)
        let scale = longest / max(box.width, box.height)
        let width = max(1, Int(box.width * scale)), height = max(1, Int(box.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ConversionError.renderFailed }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(source)
        guard let image = context.makeImage() else { throw ConversionError.renderFailed }
        return Picture(image: image, turn: ((page.rotation % 360) + 360) % 360)
    }

    /// The system prepares its recognition model the first time a program uses it, which takes up to half a minute.
    /// Asking again meanwhile, even from another program, makes it fail. So go one at a time until something was read.
    private static var isReady = false

    /// Call it from one thread at a time.
    static func read(_ pictures: [Picture]) -> [Result<[Word], ConversionError>] {
        var results: [Result<[Word], ConversionError>] = []
        while !isReady, results.count < pictures.count {
            let result = alone { ConversionError.catching { try words(in: pictures[results.count]) } }
            if case .success(let words) = result, !words.isEmpty { isReady = true }
            results.append(result)
        }
        let first = results.count, lock = NSLock()
        results += [Result<[Word], ConversionError>](repeating: .success([]), count: pictures.count - first)
        DispatchQueue.concurrentPerform(iterations: pictures.count - first) { offset in
            let result = ConversionError.catching { try words(in: pictures[first + offset]) }
            lock.withLock { results[first + offset] = result }
        }
        return results
    }

    /// Holds a lock file, so that other copies of this code (such as tests side by side) wait.
    private static func alone<T>(_ body: () -> T) -> T {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-text-recognition.lock").path
        let descriptor = open(path, O_RDWR | O_CREAT, 0o600)
        guard descriptor >= 0 else { return body() }
        defer { close(descriptor) }  // Closing it lets go of the lock.
        flock(descriptor, LOCK_EX)
        return body()
    }

    private static func words(in picture: Picture) throws -> [Word] {
        var best = try lines(in: picture.image, turn: picture.turn)
        // Pages scanned sideways or upside down give little or nothing: try the other ways round.
        if score(best) < 30 {
            for extra in [90, 270, 180] {
                let other = try lines(in: picture.image, turn: (picture.turn + extra) % 360)
                if score(other) > score(best) * 1.5 + 5 { best = other }
            }
        }
        return best.flatMap(\.words)
    }

    private struct Line {
        let words: [Word]
        let characters: Int
        let confidence: Float
    }

    private static func score(_ lines: [Line]) -> Double { lines.reduce(0) { $0 + Double($1.characters) * Double($1.confidence) } }

    private static func lines(in image: CGImage, turn: Int) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let orientation: CGImagePropertyOrientation = [90: .right, 180: .down, 270: .left][turn] ?? .up
        try perform(request, VNImageRequestHandler(cgImage: image, orientation: orientation))
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            var ranges: [Range<String.Index>] = []
            text.enumerateSubstrings(in: text.startIndex..., options: [.byComposedCharacterSequences]) { character, range, _, _ in
                guard character?.first?.isWhitespace == false else { return }
                if let last = ranges.last, last.upperBound == range.lowerBound { ranges[ranges.count - 1] = last.lowerBound..<range.upperBound } else { ranges.append(range) }
            }
            let words = ranges.enumerated().map { index, range in
                let box = (try? candidate.boundingBox(for: range)) ?? observation
                func place(_ p: CGPoint) -> CGPoint { unturned(p, turn) }
                return Word(text: String(text[range]), bottomLeft: place(box.bottomLeft), bottomRight: place(box.bottomRight),
                            topLeft: place(box.topLeft), endsLine: index == ranges.count - 1)
            }
            return Line(words: words, characters: text.count, confidence: candidate.confidence)
        }
    }

    /// Another program may be preparing the model at the same moment, so wait and try again.
    private static func perform(_ request: VNRequest, _ handler: VNImageRequestHandler) throws {
        let deadline = Date(timeIntervalSinceNow: 60)
        while true {
            do { return try handler.perform([request]) } catch {
                guard Date() < deadline else { throw ConversionError("the text couldn't be read (\(error.localizedDescription))") }
                Thread.sleep(forTimeInterval: 2)
            }
        }
    }

    /// From a point on the page as shown to the same point on the unturned page.
    static func unturned(_ p: CGPoint, _ turn: Int) -> CGPoint {
        switch turn {
        case 90: return CGPoint(x: 1 - p.y, y: p.x)
        case 180: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case 270: return CGPoint(x: p.y, y: 1 - p.x)
        default: return p
        }
    }
}
