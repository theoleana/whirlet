import ConverterCore
import CoreGraphics
import CoreText
import Foundation
import Vision

/// Text recognition by macOS. It runs on this Mac and needs no connection.
///
/// macOS prepares its models when a program first needs them: 15 to 40 seconds for the usual one, and as long again for Arabic and for
/// Hindi, which it may also try on a photo without either. After an update of macOS or of the program it starts over. Later reads take a
/// fraction of a second. Reads go one at a time, because several at once were measured to be no faster.
public enum TextReader {
    /// What to tell people when it takes long.
    public static let patience = "macOS is getting its text reader ready. This only happens now and then."

    private static let queue = DispatchQueue(label: "text reading", qos: .userInitiated)
    private static let state = NSLock()
    /// Something was read, so the usual model is ready.
    private static var ready = false
    private static var lastRead: Date?

    /// When text was last read for someone, and not only to prepare. Nil if it wasn't since the program started.
    public static var lastUse: Date? { state.withLock { lastRead } }

    /// Waits for the result, but no longer than until `isStopped`. `onWait` gets true if macOS seems to be preparing, and false when that is over.
    public static func read(_ image: CGImage, orientation: CGImagePropertyOrientation = .up, corrects: Bool = true,
                            isStopped: () -> Bool = { false }, onWait: (Bool) -> Void = { _ in }) throws -> [VNRecognizedTextObservation] {
        if isStopped() { throw ConversionError.cancelled }
        let task = Task(image, orientation, corrects), start = Date()
        queue.async { task.run() }
        var waited = false
        while task.done.wait(timeout: .now() + 0.1) == .timedOut {
            // macOS goes on preparing by itself, so that the work isn't wasted.
            if isStopped() { task.abandon(); throw ConversionError.cancelled }
            if !waited, Date().timeIntervalSince(start) > 2.5 { waited = true; onWait(true) }
        }
        if waited { onWait(false) }
        let found = try task.result.get()
        state.withLock { lastRead = Date() }
        return found
    }

    /// Has macOS prepare all its models with small made-up pictures. Others may read in between. `then` gets false if something failed.
    public static func prepare(then: @escaping (Bool) -> Void) {
        let tasks = samples.compactMap(picture).map { Task($0, .up, true) }
        for task in tasks { queue.async(qos: .utility) { task.run() } }
        queue.async(qos: .utility) { then(tasks.count == samples.count && tasks.allSatisfy { (try? $0.result.get()) != nil }) }
    }

    /// One for each model.
    static let samples = ["Hello, this is text", "مرحبا هذا نص في الصورة", "नमस्ते यह चित्र में पाठ है"]

    static func picture(_ words: String) -> CGImage? {
        guard let context = CGContext(data: nil, width: 700, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 700, height: 120))
        let font = CTFontCreateUIFontForLanguage(.system, 40, nil)!
        context.textPosition = CGPoint(x: 30, y: 45)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.init(kCTFontAttributeName as String): font])), context)
        return context.makeImage()
    }

    private final class Task {
        let done = DispatchSemaphore(value: 0)
        private(set) var result: Result<[VNRecognizedTextObservation], ConversionError> = .failure(.textUnread)
        private let image: CGImage, orientation: CGImagePropertyOrientation, corrects: Bool
        private let lock = NSLock()
        private var abandoned = false

        init(_ image: CGImage, _ orientation: CGImagePropertyOrientation, _ corrects: Bool) {
            (self.image, self.orientation, self.corrects) = (image, orientation, corrects)
        }

        func abandon() { lock.withLock { abandoned = true } }
        private var isAbandoned: Bool { lock.withLock { abandoned } }

        /// Only on `queue`.
        func run() {
            defer { done.signal() }
            result = ConversionError.catching {
                guard !state.withLock({ ready }) else { return try perform() }
                // Two programs preparing at once make each other fail. So the first time, other copies of this code wait.
                return try alone { try perform() }
            }
        }

        private func perform() throws -> [VNRecognizedTextObservation] {
            let deadline = Date(timeIntervalSinceNow: 60)
            while !isAbandoned {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = corrects
                request.automaticallyDetectsLanguage = true
                do {
                    try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
                    let found = request.results ?? []
                    if !found.isEmpty { state.withLock { ready = true } }
                    return found
                } catch {
                    // Another program may be preparing at this moment.
                    guard Date() < deadline else { throw ConversionError.textUnread }
                    pause(1)
                }
            }
            throw ConversionError.cancelled
        }

        /// Holds a lock file, but goes ahead after a while in case another program is stuck.
        private func alone<T>(_ body: () throws -> T) throws -> T {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-text-recognition.lock").path
            let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { return try body() }
            defer { close(descriptor) }  // Closing it lets go of the lock.
            let deadline = Date(timeIntervalSinceNow: 90)
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0, Date() < deadline {
                if isAbandoned { throw ConversionError.cancelled }
                pause(0.2)
            }
            return try body()
        }

        private func pause(_ seconds: TimeInterval) {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end, !isAbandoned { Thread.sleep(forTimeInterval: 0.1) }
        }
    }
}

extension ConversionError {
    /// Not the same as finding no text.
    public static let textUnread = ConversionError("macOS couldn't read the text just now, so try again in a minute")
}
