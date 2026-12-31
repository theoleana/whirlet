import ConverterCore
import ConverterRegistry
import Foundation

// CheckConverters                  check all converters and list them; fails if something is wrong
// CheckConverters --options a.pdf b.pdf    what the wheel would offer for these file names
// CheckConverters --options-from file      the same for many lines of names separated by "+"
// CheckConverters --run <option> files…    convert, as a drop on the wheel would
// CheckConverters --run-and-undo <option> files…    the same, then Undo: moves the results to the Trash
// CheckConverters --install <id>    download a program such as pandoc, as the app does after asking

let catalog = Catalog(ConverterRegistry.allConverters)
let arguments = Array(CommandLine.arguments.dropFirst())

func titles(_ files: [URL]) -> String { catalog.options(for: files).map(\.title).joined(separator: ",") }

switch arguments.first {
case "--options":
    print(titles(arguments.dropFirst().map { URL(fileURLWithPath: $0) }))
case "--options-from":
    for line in try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n") {
        let names = line.split(separator: "+").map(String.init)
        print(names.joined(separator: "+"), titles(names.enumerated().map { URL(fileURLWithPath: "/x/f\($0.offset).\($0.element)") }))
    }
case "--install":
    guard let program = catalog.downloads.first(where: { $0.id == arguments.dropFirst().first }) else {
        print("Programs: \(catalog.downloads.map(\.id).joined(separator: ", "))")
        exit(1)
    }
    let job = Job()
    job.onProgress { progress in FileHandle.standardError.write(Data("  \(progress.text ?? "")\n".utf8)) }
    do { try Installer.shared.install(program, job: job) } catch { print((error as? ConversionError)?.message ?? "\(error)"); exit(1) }
    print("\(program.name): \(program.find()?.programs.path ?? "?")")
case "--run", "--run-and-undo":
    guard arguments.count > 2, let option = catalog.options.first(where: { $0.id == arguments[1] }) else {
        print("Options: \(catalog.options.map(\.id).joined(separator: ", "))")
        exit(1)
    }
    let files = arguments.dropFirst(2).map { URL(fileURLWithPath: $0) }
    var job = Job()
    do {
        if let request = try catalog.input(for: option, files: files) {
            if request.signature != nil { throw ConversionError("it needs the app's signature window") }
            if request.filling != nil { throw ConversionError("it needs the app's window for filling in") }
            // Read from standard input, never from the arguments, which other programs can see.
            func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
            say("\(request.title): type \(request.size != nil ? "a number of MB" : request.text != nil ? "the text" : request.choice.map { "one of \($0.choices.map(\.id).joined(separator: ", "))" } ?? (request.crop != nil ? "x y width height in percent from the top left, then if you like a turn (0, 90, 180, 270) and degrees to straighten, such as 10 10 80 80 90 -2" : request.areas != nil ? "areas as page x y width height, in percent from the top left and separated by commas, such as 1 10 20 50 5" : request.picture != nil ? "width x height, such as 1080x1350, 1080x or 1080x1350 border" : request.pages != nil ? "the pages to keep in their new order, such as 3, 1r, 2 (r, l, u: turned right, left, upside down)" : request.time != nil ? "a start and an end with a dash between, such as 0:10-0:30" : "the password")), then Return")
            while let line = readLine() {
                var trouble: String?
                if let size = request.size {
                    switch SizeQuestion.bytes(from: line) {
                    case .success(let bytes): trouble = size.check(bytes); job = Job(sizeLimit: bytes)
                    case .failure(let error): trouble = error.message
                    }
                } else if let time = request.time {
                    let parts = line.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                    switch time.range(from: parts.first ?? "", to: parts.count > 1 ? parts[1] : "") {
                    case .success(let range): trouble = time.check(range); job = Job(timeRange: range)
                    case .failure(let error): trouble = error.message.isEmpty ? "Nothing typed" : error.message
                    }
                } else if let choice = request.choice {
                    if choice.choices.contains(where: { $0.id == line }) { job = Job(choice: line) } else { trouble = "Not one of the choices" }
                } else if let picture = request.picture {
                    let border = line.hasSuffix(" border"), sides = line.replacingOccurrences(of: " border", with: "").split(separator: "x", omittingEmptySubsequences: false).map(String.init)
                    switch PictureSizeQuestion.size(width: sides.first ?? "", height: sides.count > 1 ? sides[1] : "", fit: border ? .border : .crop) {
                    case .success(let size): trouble = picture.check(size); job = Job(pictureSize: size)
                    case .failure(let error): trouble = error.message.isEmpty ? "Nothing typed" : error.message
                    }
                } else if let question = request.crop {
                    let n = line.split(separator: " ").compactMap { Double($0) }
                    let crop = n.count < 4 ? nil : PictureCrop(turn: n.count > 4 ? Int(n[4]) : 0, angle: n.count > 5 ? n[5] : 0, rect: CGRect(x: n[0] / 100, y: n[1] / 100, width: n[2] / 100, height: n[3] / 100))
                    if let crop, crop.problem(in: question.size) == nil { job = Job(crop: crop) } else { trouble = crop?.problem(in: question.size) ?? "Type four numbers" }
                } else if request.areas != nil {
                    let areas = line.split(separator: ",").compactMap { part -> PageArea? in
                        let n = part.split(separator: " ").compactMap { Double($0) }
                        return n.count == 5 ? PageArea(index: Int(n[0]) - 1, rect: CGRect(x: n[1] / 100, y: n[2] / 100, width: n[3] / 100, height: n[4] / 100)) : nil
                    }
                    if let problem = PageArea.problem(areas) { trouble = problem } else { job = Job(areas: areas) }
                } else if request.pages != nil {
                    if let pages = PageQuestion.pages(from: line) { job = Job(pages: pages) } else { trouble = "Type page numbers such as 3, 1r, 2" }
                } else if let text = request.text {
                    switch TextQuestion.text(from: line) {
                    case .success(let words): trouble = text.check(words); job = Job(text: words)
                    case .failure(let error): trouble = error.message
                    }
                } else {
                    trouble = line.isEmpty ? (request.isOptional ? nil : "Nothing typed") : request.check(Secret(line))
                    job = Job(password: Secret(line))
                }
                guard let problem = trouble else { break }
                job = Job()
                say(problem)
            }
        }
    } catch let error as ConversionError {
        print(Feedback(option, files: files.count, refused: error))
        exit(1)
    }
    job.onProgress { progress in
        let percent = progress.fraction.map { "\(Int($0 * 100))% " } ?? ""
        FileHandle.standardError.write(Data("  \(percent)\(progress.text ?? "")\n".utf8))
    }
    DispatchQueue.global().async { [job] in
        let results = catalog.run(option, on: files, job: job)
        let feedback = Feedback(option, combines: catalog.combines(option), files: files.count, results: results)
        print(feedback.title, feedback.details, feedback.isFailure)
        if arguments[0] == "--run-and-undo", let record = UndoRecord(job.saved) {
            let undone = record.undo().feedback
            print("Undo: \(record.name) →", undone.title, undone.details, undone.isFailure)
            exit(undone.isFailure ? 1 : 0)
        }
        exit(feedback.isFailure ? 1 : 0)
    }
    RunLoop.main.run()  // Some converters draw on the main thread.
default:
    for converter in catalog.converters.sorted(by: { $0.info.id < $1.info.id }) {
        let info = converter.info
        print("\(info.id): \(info.accepts.joined(separator: " ")) → \(info.produces.joined(separator: " ")) [\(info.option.title)]")
        for tool in info.tools {
            do { _ = try tool.locate() } catch let error as ConversionError {
                // A missing app is the user's choice; a missing bundled tool is a broken build.
                if case .app = tool {} else if case .download = tool {} else { print("ERROR: \(info.id): \(error.message). Run scripts/fetch-tools.sh."); exit(1) }
                print("  note: \(error.message)")
            }
        }
    }
    let problems = catalog.problems()
    problems.forEach { print("ERROR: \($0)") }
    exit(problems.isEmpty ? 0 : 1)
}
