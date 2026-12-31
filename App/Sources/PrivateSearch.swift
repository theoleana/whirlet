import ConverterCore
import Foundation
import PDFKit
import TextReading

/// Goes through the pages of a PDF for private details. Pages without text, such as scans, are read with macOS's own text recognition.
enum PrivateSearch {
    struct Item {
        let kind: PrivateDetails.Kind
        /// As it is written the first time.
        let text: String
        var areas: [PageArea]
        var pages: [Int] { Set(areas.map(\.index)).sorted() }
    }

    struct Result {
        var items: [Item] = []
        /// Scans whose words were recognised, which is less certain than real text.
        var recognised = 0
        /// Nothing could be read on these.
        var unreadable = 0
        var searched = 0
        var pageCount = 0
    }

    private struct PageText {
        let index: Int
        let text: String
        var isRecognised = false
        let areas: (NSRange) -> [PageArea]
    }

    /// `progress` gets the page it is at, counted from 1. When stopped, the result covers the pages up to there.
    static func run(in document: PDFDocument, isStopped: () -> Bool, progress: (Int) -> Void = { _ in }) -> Result {
        var result = Result(pageCount: document.pageCount), pages: [PageText] = []
        for index in 0..<document.pageCount where !isStopped() {
            progress(index + 1)
            autoreleasepool {
                result.searched += 1
                guard let page = document.page(at: index) else { return result.unreadable += 1 }
                let text = page.string ?? ""
                if text.contains(where: { $0.isLetter || $0.isNumber }) {
                    pages.append(PageText(index: index, text: text) { areas(of: $0, on: page, index) })
                } else if let read = recognise(page, index, isStopped) {
                    result.recognised += 1
                    pages.append(read)
                } else if isStopped() {
                    result.searched -= 1  // Stopped in the middle of it.
                } else { result.unreadable += 1 }
            }
        }

        var order: [String] = [], items: [String: Item] = [:]
        func add(_ kind: PrivateDetails.Kind, _ text: String, _ areas: [PageArea]) {
            guard !areas.isEmpty else { return }
            let key = "\(kind) " + text.split(whereSeparator: \.isWhitespace).joined(separator: kind == .name || kind == .address ? " " : "").lowercased()
            if items[key] == nil {
                order.append(key)
                items[key] = Item(kind: kind, text: text.split(whereSeparator: \.isWhitespace).joined(separator: " "), areas: [])
            }
            for area in areas where !items[key]!.areas.contains(area) { items[key]!.areas.append(area) }
        }
        for page in pages {
            for match in PrivateDetails.find(in: page.text) {
                let range = page.isRecognised && [.phone, .card].contains(match.kind) ? wholeNumber(match.range, in: page.text as NSString) : match.range
                add(match.kind, (page.text as NSString).substring(with: range), page.areas(range))
            }
        }
        for name in items.values.filter({ $0.kind == .name }).map(\.text) {
            for page in pages { for range in PrivateDetails.places(of: name, in: page.text) { add(.name, name, page.areas(range)) } }
        }
        let place = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        result.items = items.sorted { ($0.value.kind.rawValue, place[$0.key]!) < ($1.value.kind.rawValue, place[$1.key]!) }.map(\.value)
        return result
    }

    /// Beside Arabic or Hebrew, the groups of a number are often recognised in another order, as in "4567 123 50 971+". Then only some of
    /// them look like a phone or card number, so this takes in the groups beside them, on each side as many as could still belong to it,
    /// and not a whole row of a table. The letters nearby may have been recognised as Latin ones, so it can't depend on those.
    static func wholeNumber(_ range: NSRange, in text: NSString) -> NSRange {
        func groups(_ pattern: String, _ part: NSRange) -> [NSRange] {
            (try? NSRegularExpression(pattern: pattern))?.matches(in: text as String, range: part).map(\.range) ?? []
        }
        func digits(_ part: NSRange) -> Int { text.substring(with: part).filter(\.isNumber).count }
        let group = #"[+(]*\p{N}[\p{N}()+./-]*"#
        // What touches it always belongs to it.
        let core = groups(group, text.lineRange(for: range)).filter { NSIntersectionRange($0, range).length > 0 }.reduce(range, NSUnionRange)
        guard let row = groups("\(group)(?:[ ]+\(group))*", text.lineRange(for: range)).first(where: { NSIntersectionRange($0, core).length > 0 }) else { return core }
        let beside = groups(group, row).filter { NSIntersectionRange($0, core).length == 0 }
        func taken(_ side: [NSRange]) -> NSRange {
            var all = core, count = digits(core)
            for next in side {
                count += digits(next)
                guard count <= 16 else { break }  // A card number. Phone numbers are shorter.
                all = NSUnionRange(all, next)
            }
            return all
        }
        return NSUnionRange(taken(beside.filter { $0.location > core.location }), taken(beside.filter { $0.location < core.location }.reversed()))
    }

    /// One for each line, a little larger than the letters, so that no edge peeks out.
    static func areas(of range: NSRange, on page: PDFPage, _ index: Int) -> [PageArea] {
        let box = page.bounds(for: .cropBox)
        return (page.selection(for: range)?.selectionsByLine() ?? []).map { $0.bounds(for: page) }.filter { $0.width > 0 && $0.height > 0 }
            .compactMap { PageArea(index: index, pageRect: $0.insetBy(dx: -1, dy: -1), box: box, rotation: page.rotation).onPage }
    }

    private static func recognise(_ page: PDFPage, _ index: Int, _ isStopped: () -> Bool) -> PageText? {
        guard let picture = picture(of: page) else { return nil }
        // Correcting would turn numbers and rare names into words.
        guard let found = try? TextReader.read(picture, corrects: false, isStopped: isStopped) else { return nil }
        var text = "", lines: [(range: NSRange, line: TextLine)] = []
        for line in found {
            lines.append((NSRange(location: (text as NSString).length, length: (line.text as NSString).length), line))
            text += line.text + "\n"
        }
        guard !lines.isEmpty else { return nil }
        return PageText(index: index, text: text, isRecognised: true) { wanted in
            lines.compactMap { range, line in
                let part = NSIntersectionRange(range, wanted)
                guard part.length > 0, let inLine = Range(NSRange(location: part.location - range.location, length: part.length), in: line.text),
                      let box = line.box(of: inLine) else { return nil }
                // Its boxes aren't exact, so these get more room.
                let more = box.height * 0.15
                return PageArea(index: index, rect: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height).insetBy(dx: -more, dy: -more)).onPage
            }
        }
    }

    /// As people see the page, sharp enough for small print.
    private static func picture(of page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .cropBox), size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(220.0 / 72, 3500 / max(size.width, size.height))
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }
}
