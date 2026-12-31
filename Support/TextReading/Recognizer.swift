import ConverterCore
import CoreGraphics
import Foundation
import Vision

/// The reading itself, by macOS, in whichever program this runs.
enum Recognizer {
    struct Wish: Codable, Equatable {
        var orientation: UInt32 = CGImagePropertyOrientation.up.rawValue
        var corrects = true
        /// Nobody waits for it.
        var isQuiet = false
    }

    private static let state = NSLock()
    /// Something was read, so the usual model is ready.
    private static var ready = false

    /// `isStopped` ends the waiting for other programs, but not the work of macOS.
    static func read(_ image: CGImage, _ wish: Wish, isStopped: () -> Bool = { false }) throws -> [TextLine] {
        guard !state.withLock({ ready }) else { return try perform(image, wish, isStopped) }
        // Two programs preparing at once make each other fail. So the first time, other copies of this code wait.
        return try alone(isStopped) { try perform(image, wish, isStopped) }
    }

    private static func perform(_ image: CGImage, _ wish: Wish, _ isStopped: () -> Bool) throws -> [TextLine] {
        let deadline = Date(timeIntervalSinceNow: 60)
        while !isStopped() {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = wish.corrects
            request.automaticallyDetectsLanguage = true
            do {
                return try autoreleasepool {
                    try VNImageRequestHandler(cgImage: image, orientation: CGImagePropertyOrientation(rawValue: wish.orientation) ?? .up).perform([request])
                    let found = (request.results ?? []).compactMap(TextLine.init)
                    if !found.isEmpty { state.withLock { ready = true } }
                    return found
                }
            } catch {
                // Another program may be preparing at this moment.
                guard Date() < deadline else { throw ConversionError.textUnread }
                pause(1, isStopped)
            }
        }
        throw ConversionError.cancelled
    }

    /// Holds a lock file, but goes ahead after a while in case another program is stuck.
    private static func alone<T>(_ isStopped: () -> Bool, _ body: () throws -> T) throws -> T {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-text-recognition.lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return try body() }
        defer { close(descriptor) }  // Closing it lets go of the lock.
        let deadline = Date(timeIntervalSinceNow: 90)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0, Date() < deadline {
            if isStopped() { throw ConversionError.cancelled }
            pause(0.2, isStopped)
        }
        return try body()
    }

    private static func pause(_ seconds: TimeInterval, _ isStopped: () -> Bool) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end, !isStopped() { Thread.sleep(forTimeInterval: 0.1) }
    }
}
