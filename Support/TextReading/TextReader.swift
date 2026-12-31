import ConverterCore
import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Text recognition by macOS. It runs on this Mac and needs no connection.
///
/// macOS prepares its models when a program first needs them: 15 to 40 seconds for the usual one, and as long again for Arabic and for
/// Hindi, which it may also try on a photo without either. After an update of macOS or of the program it starts over. Later reads take a
/// fraction of a second. Reads go one at a time, because several at once were measured to be no faster.
public enum TextReader {
    /// What to tell people when it takes long.
    public static let patience = "macOS is getting its text reader ready. This only happens now and then."

    /// Set by the app to its own program, which then calls `serveIfAsked` first of all. Reads happen there, so that nothing of them stays
    /// in the app's memory. Without it, as in tests, they happen in this program.
    public static var program: URL?

    /// For the start of the program that `program` names. Doesn't return in the helper.
    public static func serveIfAsked() {
        if CommandLine.arguments.dropFirst().first == ReadingHelper.argument { ReadingHelper.serve() }
    }

    private static let queue = DispatchQueue(label: "text reading", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private static let state = NSLock()
    private static var lastRead: Date?
    /// Only on `queue`, except to stop it.
    private static var helper: ReadingHelper?
    private static var uses = 0
    /// How long the helper stays for the next page or photo.
    static let rest: TimeInterval = 5
    /// Reads that someone waits for.
    private static var wanted = 0
    private static var preparing: Preparation?

    /// When text was last read for someone, and not only to prepare. Nil if it wasn't since the program started.
    public static var lastUse: Date? { state.withLock { lastRead } }

    /// Waits for the result, but no longer than until `isStopped`. `onWait` gets true if macOS seems to be preparing, and false when that is over.
    public static func read(_ image: CGImage, orientation: CGImagePropertyOrientation = .up, corrects: Bool = true,
                            isStopped: () -> Bool = { false }, onWait: (Bool) -> Void = { _ in }) throws -> [TextLine] {
        if isStopped() { throw ConversionError.cancelled }
        let task = Task(image, Recognizer.Wish(orientation: orientation.rawValue, corrects: corrects)), start = Date()
        state.withLock { wanted += 1 }
        defer { state.withLock { wanted -= 1 } }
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

    /// Has macOS prepare all its models with small made-up pictures. Others may read in between. `then` gets false if something failed or it was stopped.
    public static func prepare(then: @escaping (Bool) -> Void) {
        let tasks = samples.compactMap(picture).map { Task($0, Recognizer.Wish(isQuiet: true)) }, preparation = Preparation(tasks)
        state.withLock { preparing = preparation }
        for task in tasks { queue.async(qos: .utility) { task.run() } }
        queue.async(qos: .utility) {
            state.withLock { if preparing === preparation { preparing = nil } }
            then(tasks.count == samples.count && tasks.allSatisfy { (try? $0.result.get())?.isEmpty == false })
        }
    }

    /// Ends `prepare` at once, unless someone is waiting to read, who needs what it is doing.
    public static func stopPreparing() {
        state.withLock {
            guard let preparing, wanted == 0 else { return }
            preparing.tasks.forEach { $0.abandon() }
            helper?.stop()
        }
    }

    private final class Preparation {
        let tasks: [Task]
        init(_ tasks: [Task]) { self.tasks = tasks }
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
        private(set) var result: Result<[TextLine], ConversionError> = .failure(.textUnread)
        private let image: CGImage, wish: Recognizer.Wish
        private let lock = NSLock()
        private var abandoned = false

        init(_ image: CGImage, _ wish: Recognizer.Wish) { (self.image, self.wish) = (image, wish) }

        func abandon() { lock.withLock { abandoned = true } }
        private var isAbandoned: Bool { lock.withLock { abandoned } }

        /// Only on `queue`.
        func run() {
            defer { done.signal() }
            guard !isAbandoned else { return result = .failure(.cancelled) }
            result = ConversionError.catching {
                guard let program else { return try Recognizer.read(image, wish, isStopped: { self.isAbandoned }) }
                return try helped(program)
            }
        }

        private func helped(_ program: URL) throws -> [TextLine] {
            // A helper that has just ended, or was ended by macOS, gets one successor.
            for _ in 1...2 {
                guard let helper = TextReader.helper(program) else { return try Recognizer.read(image, wish, isStopped: { self.isAbandoned }) }
                defer { TextReader.helperRests() }
                // Stopped while it was starting.
                if isAbandoned { TextReader.dismissHelper(); throw ConversionError.cancelled }
                do {
                    guard let lines = try helper.read(image, wish) else { throw ConversionError.textUnread }
                    return lines
                } catch let error as ConversionError { throw error } catch {
                    TextReader.dismissHelper()
                    if isAbandoned { throw ConversionError.cancelled }
                }
            }
            throw ConversionError.textUnread
        }
    }

    // MARK: The helper. Only on `queue`.

    private static func helper(_ program: URL) -> ReadingHelper? {
        if let helper { return helper }
        let new = try? ReadingHelper(program)
        state.withLock { helper = new }
        return new
    }

    private static func dismissHelper() {
        helper?.close()
        state.withLock { helper = nil }
    }

    private static func helperRests() {
        uses += 1
        let use = uses
        queue.asyncAfter(deadline: .now() + rest) { if uses == use { dismissHelper() } }
    }
}

extension ConversionError {
    /// Not the same as finding no text.
    public static let textUnread = ConversionError("macOS couldn't read the text just now, so try again in a minute")
}
