import CoreGraphics
import Foundation

/// A second copy of this program that only reads text and then quits. macOS keeps its text reader, and the words it read last,
/// in memory for as long as the program runs that used it. The picture goes there and the words come back through pipes, never through a file.
final class ReadingHelper {
    static let argument = "--read-text"

    struct Broken: Error {}

    private struct Order: Codable {
        let width, height: Int
        let wish: Recognizer.Wish
    }

    /// Without lines if macOS couldn't read it.
    private struct Answer: Codable { let lines: [TextLine]? }

    // MARK: In the app

    private let process = Process()
    private let input = Pipe(), output = Pipe()
    /// How long one picture may take before the helper counts as frozen. macOS may prepare three models first, up to 40 seconds each,
    /// after waiting for another program. Time in which the Mac sleeps doesn't count. Replaced in tests.
    static var patience: TimeInterval = 240

    init(_ program: URL) throws {
        process.executableURL = program
        process.arguments = [Self.argument]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // If it is gone, writing must fail quietly instead of ending the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    /// Nil if macOS couldn't read it. Throws if the helper is gone, or was frozen and has been ended for it.
    func read(_ image: CGImage, _ wish: Recognizer.Wish) throws -> [TextLine]? {
        // Ending it closes the pipes, so nothing below waits any longer. A frozen program may not listen to `terminate`.
        let limit = DispatchWorkItem { [process] in if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.patience, execute: limit)
        defer { limit.cancel() }
        try autoreleasepool {
            guard let canvas = Self.canvas(image.width, image.height), let pixels = canvas.data else { throw Broken() }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let to = input.fileHandleForWriting.fileDescriptor
            try Self.send(JSONEncoder().encode(Order(width: image.width, height: image.height, wish: wish)), to)
            try Self.write(UnsafeRawBufferPointer(start: pixels, count: canvas.bytesPerRow * canvas.height), to)
        }
        guard var answer = try Self.receive(output.fileHandleForReading.fileDescriptor) else { throw Broken() }
        defer { answer.wipe() }
        return try JSONDecoder().decode(Answer.self, from: answer).lines
    }

    /// It quits once it has nothing left to do.
    func close() { try? input.fileHandleForWriting.close() }

    /// Safe from any thread.
    func stop() { if process.isRunning { process.terminate() } }

    // MARK: In the helper

    /// Reads what it is sent until the app closes the pipe or is gone itself.
    static func serve() -> Never {
        while let order = try? receive(STDIN_FILENO).flatMap({ try JSONDecoder().decode(Order.self, from: $0) }) {
            autoreleasepool {
                guard order.width > 0, order.height > 0, let canvas = canvas(order.width, order.height), let pixels = canvas.data,
                      (try? fill(UnsafeMutableRawBufferPointer(start: pixels, count: canvas.bytesPerRow * canvas.height), STDIN_FILENO)) == true,
                      let image = canvas.makeImage() else { exit(1) }
                let done = DispatchSemaphore(value: 0)
                var lines: [TextLine]?
                DispatchQueue.global(qos: order.wish.isQuiet ? .utility : .userInitiated).async {
                    lines = try? Recognizer.read(image, order.wish)
                    done.signal()
                }
                done.wait()
                guard let answer = try? JSONEncoder().encode(Answer(lines: lines)), (try? send(answer, STDOUT_FILENO)) != nil else { exit(1) }
            }
        }
        exit(0)
    }

    // MARK: Both

    /// Both sides make the same one, so that the bytes fit. It keeps what is see-through.
    private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// The length comes first.
    private static func send(_ data: Data, _ descriptor: Int32) throws {
        try withUnsafeBytes(of: UInt64(data.count)) { try write($0, descriptor) }
        try data.withUnsafeBytes { try write($0, descriptor) }
    }

    /// Nil if the other side has closed the pipe.
    private static func receive(_ descriptor: Int32) throws -> Data? {
        var count = UInt64(0)
        guard try withUnsafeMutableBytes(of: &count, { try fill($0, descriptor) }) else { return nil }
        guard count < 1 << 30 else { throw Broken() }
        var data = Data(count: Int(count))
        guard try data.withUnsafeMutableBytes({ try fill($0, descriptor) }) else { throw Broken() }
        return data
    }

    private static func write(_ bytes: UnsafeRawBufferPointer, _ descriptor: Int32) throws {
        var done = 0
        while done < bytes.count {
            let count = Darwin.write(descriptor, bytes.baseAddress! + done, min(bytes.count - done, 1 << 20))
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw Broken() }
            done += count
        }
    }

    /// False if the pipe was closed before the first byte.
    private static func fill(_ bytes: UnsafeMutableRawBufferPointer, _ descriptor: Int32) throws -> Bool {
        var done = 0
        while done < bytes.count {
            let count = Darwin.read(descriptor, bytes.baseAddress! + done, min(bytes.count - done, 1 << 20))
            if count < 0, errno == EINTR { continue }
            if count == 0, done == 0 { return false }
            guard count > 0 else { throw Broken() }
            done += count
        }
        return true
    }
}

extension Data {
    /// Overwrites it, for words out of someone's picture. Memory that a program has finished with otherwise keeps its contents for a while.
    public mutating func wipe() {
        withUnsafeMutableBytes { if let start = $0.baseAddress { _ = memset_s(start, $0.count, 0, $0.count) } }
    }
}
