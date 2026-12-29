import Foundation

/// A program on this Mac that a converter runs. Everything stays on the device.
public enum Tool: Sendable, Equatable {
    /// Part of macOS, such as "/usr/bin/unzip".
    case system(String)
    /// An app the user installed. `path` is the program inside it.
    case app(name: String, path: String)
    /// A program of the owner's or, if there is none, one that Whirlet downloads after asking. `program` is its file name.
    case download(Download, program: String)
    /// Shipped inside Whirlet. Described by `Converters/<folder>/Tools/<name>.tool`, where `path` is the program
    /// within the unpacked download, or compiled from `Converters/<folder>/Helpers/<name>/`, where `path` is `name` again.
    case bundled(folder: String, name: String, path: String)

    /// Where the program is, or an error the user can act on.
    public func locate() throws -> URL {
        let url: URL
        switch self {
        case .system(let path), .app(_, let path): url = URL(fileURLWithPath: path)
        case .download(let download, let program):
            guard let found = download.find() else { throw missing }
            url = found.programs.appendingPathComponent(program)
        case .bundled(let folder, let name, let path):
            url = Self.bundledFolder.appendingPathComponent(folder).appendingPathComponent(name).appendingPathComponent(path)
        }
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw missing }
        return url
    }

    private var missing: ConversionError {
        switch self {
        case .system(let path): return ConversionError("this needs \(path), which is missing from this Mac")
        case .app(let name, _): return ConversionError("this needs \(name), which isn't in your Applications folder")
        case .download(let download, _): return ConversionError("this needs \(download.name), which isn't on this Mac")
        case .bundled(_, let name, _): return ConversionError("\(name), which this needs, is missing from Whirlet")
        }
    }

    /// Inside the app; the scripts point tests and checks at the same files with FC_TOOLS_DIR.
    private static var bundledFolder: URL {
        if let folder = ProcessInfo.processInfo.environment["FC_TOOLS_DIR"] { return URL(fileURLWithPath: folder) }
        return (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Tools")
    }
}

extension Job {
    public struct ToolResult {
        public let status: Int32
        public let output: Data
        public let errors: Data
    }

    /// Runs a program and waits for it. Throws `.timedOut` or `.cancelled` after stopping it.
    /// `stdin` is given to the program as its input: the safe way to pass it a password.
    /// `lines` gets each line the program prints, to stdout or stderr, as it comes: read progress from it and call `report`.
    /// `environment` is added to the app's own. Output beyond what a pipe holds is read as it comes.
    public func run(_ program: URL, _ arguments: [String], in folder: URL? = nil,
                    environment: [String: String] = [:], timeout: TimeInterval, stdin: Data? = nil,
                    lines: ((String) -> Void)? = nil) throws -> ToolResult {
        let process = Process(), done = DispatchSemaphore(value: 0)
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let input = stdin.map { _ in Pipe() }
        process.standardInput = input ?? FileHandle.nullDevice
        let oneAtATime = NSLock()
        let onLine = lines.map { lines in { (line: String) in oneAtATime.withLock { lines(line) } } }
        let output = Collector(onLine), errors = Collector(onLine)
        process.standardOutput = output.pipe
        process.standardError = errors.pipe
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { throw ConversionError.unreadable(error.localizedDescription) }
        if let stdin, let writer = input?.fileHandleForWriting {
            // If the program stops reading early, writing must fail quietly instead of ending the app.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                try? writer.write(contentsOf: stdin)
                try? writer.close()
            }
        }

        var timedOut = false
        whileCancellable(stop: { if process.isRunning { process.terminate() } }) {
            let deadline = DispatchTime.now() + timeout
            while done.wait(timeout: min(deadline, .now() + 0.25)) != .success {
                timedOut = DispatchTime.now() >= deadline
                guard timedOut || isCancelled else { continue }
                process.terminate()
                if done.wait(timeout: .now() + 3) != .success {  // It ignored the polite request.
                    kill(process.processIdentifier, SIGKILL)
                    _ = done.wait(timeout: .now() + 3)
                }
                return
            }
        }
        if isCancelled { throw ConversionError.cancelled }
        if timedOut { throw ConversionError.timedOut }
        return ToolResult(status: process.terminationStatus, output: output.finish(), errors: errors.finish())
    }

    private final class Collector {
        let pipe = Pipe()
        private var data = Data()
        private let lock = NSLock(), ended = DispatchSemaphore(value: 0)

        private var rest = Data()  // The line that isn't complete yet.

        init(_ onLine: ((String) -> Void)?) {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                guard let self else { return }
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; self.ended.signal() } else { self.lock.withLock { self.data.append(chunk) } }
                if let onLine { self.split(chunk, onLine) }
            }
        }

        /// Progress displays often end their lines with a carriage return.
        private func split(_ chunk: Data, _ onLine: (String) -> Void) {
            rest.append(chunk)
            var parts = rest.split(omittingEmptySubsequences: false) { $0 == 10 || $0 == 13 }
            let last = parts.removeLast()
            for part in parts where !part.isEmpty { onLine(String(decoding: part, as: UTF8.self)) }
            rest = Data(last)
            if chunk.isEmpty, !rest.isEmpty { onLine(String(decoding: rest, as: UTF8.self)); rest = Data() }
        }

        /// A helper that the tool left running may hold the pipe open, so don't wait for the end forever.
        func finish() -> Data {
            _ = ended.wait(timeout: .now() + 2)
            pipe.fileHandleForReading.readabilityHandler = nil
            return lock.withLock { data }
        }
    }
}
