import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [BlackOut()]

/// Covers places on the pages of one PDF, and takes what was there out of the file.
struct BlackOut: FileConverter {
    let info = ConverterInfo(
        id: "black-out",
        option: WheelOption(id: "black-out", title: "Black out", symbol: "rectangle.fill", order: 245,
                            failureTitle: "Couldn't black out {files}", group: .privacy),
        accepts: ["pdf"], produces: ["pdf"], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError.oneAtATime }
        _ = try PDFSupport.open(files[0])  // Refuses locked and damaged ones before the window opens.
        return .areas(of: files[0], title: "Black out", hint: "What you cover is removed for good from the copy. Covered pages become pictures, and bookmarks are left out.")
    }

    /// The result is a new file into which only what is visible gets drawn. Nothing is copied from the old one, so bookmarks,
    /// attachments, form values, notes, hidden text and document details can't come along. A page with a black box becomes a
    /// picture, so there is nothing left under the box.
    func convert(_ file: URL, job: Job) throws -> Output {
        let areas = try job.areas()
        let document = try PDFSupport.open(file), count = document.pageCount
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard PageArea.problem(areas, pageCount: count) == nil else { throw ConversionError.badAreas }
        let boxes = Dictionary(grouping: areas, by: \.index).mapValues { $0.map { $0.rect.intersection(whole) } }
        let secrets = Secrets(boxes, in: document)

        let clean = try Untagged.copy(of: document, without: Set(boxes.keys), job: job)

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ConversionError.renderFailed }
        for index in 0..<count {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(Double(index) / Double(count), "Blacking out")
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                var sheet = CGRect(origin: .zero, size: CoveredPage.shownSize(page))
                let picture = try boxes[index].map { try CoveredPage.picture(of: page, boxes: $0) }
                context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &sheet, count: MemoryLayout<CGRect>.size)] as CFDictionary)
                if let picture { context.draw(picture, in: sheet) } else {
                    context.saveGState()
                    guard let visible = clean == nil ? page : clean?.page(at: index) else { throw ConversionError.renderFailed }
                    visible.draw(with: .cropBox, to: context)
                    context.restoreGState()
                    Self.addWebLinks(of: page, leavingOut: secrets, to: context)
                }
                context.endPDFPage()
            }
        }
        context.closePDF()
        try Check.isClean(data as Data, boxes: boxes, pageCount: count)
        if job.isCancelled { throw ConversionError.cancelled }

        let url = try job.save(data as Data, in: file.deletingLastPathComponent(), name: "\(file.baseName) blacked out", type: "pdf")
        return Output(url: url, note: Self.note(boxes.keys.sorted(), secrets, document, name: file.baseName))
    }

    private static func addWebLinks(of page: PDFPage, leavingOut secrets: Secrets, to context: CGContext) {
        let toShown = page.transform(for: .cropBox)
        for note in page.annotations {
            guard let url = (note.action as? PDFActionURL)?.url ?? note.url, !secrets.appear(in: url.absoluteString.removingPercentEncoding ?? url.absoluteString) else { continue }
            context.setURL(url as CFURL, for: note.bounds.applying(toShown))
        }
    }

    private static func note(_ covered: [Int], _ secrets: Secrets, _ document: PDFDocument, name: String) -> String {
        var parts = [covered.count == 1 ? "Page \(covered[0] + 1) is now a picture" : "\(covered.count) pages are now pictures"]
        let others = (0..<document.pageCount).filter { secrets.areLeft(on: $0, text: document.page(at: $0)?.string ?? "") }
        if !others.isEmpty {
            parts.append("covered words are still on page \(others.prefix(5).map { String($0 + 1) }.joined(separator: ", "))\(others.count > 5 ? " and \(others.count - 5) more" : "")")
        }
        if secrets.appear(in: name) { parts.append("covered words are still in the file's name") }
        return parts.joined(separator: ". ").replacingOccurrences(of: ". covered", with: ". Covered")
    }
}

/// The words under the boxes, to look for elsewhere. They must never show up in a message or a log.
struct Secrets {
    private let covered: [Int: [String]]
    private let phrases: Set<String>

    init(_ boxes: [Int: [CGRect]], in document: PDFDocument) {
        covered = Dictionary(uniqueKeysWithValues: boxes.map { index, rects in (index, Self.words(under: rects, on: index, in: document)) })
        phrases = Set(covered.values.joined().filter { $0.count >= 4 })
    }

    private static func words(under rects: [CGRect], on index: Int, in document: PDFDocument) -> [String] {
        guard let page = document.page(at: index) else { return [] }
        let back = page.transform(for: .cropBox).inverted(), size = CoveredPage.shownSize(page)
        return rects.flatMap { rect -> [String] in
            let shown = CGRect(x: rect.minX * size.width, y: (1 - rect.maxY) * size.height, width: rect.width * size.width, height: rect.height * size.height)
            return (page.selection(for: shown.applying(back))?.string ?? "").components(separatedBy: .newlines).map(plain)
        }
    }

    /// Whether they can still be read on a page: more often than they were covered there.
    func areLeft(on index: Int, text: String) -> Bool {
        let text = Self.plain(text), here = covered[index] ?? []
        return phrases.contains { phrase in
            func count(_ text: String) -> Int { text.components(separatedBy: phrase).count - 1 }
            return count(text) > here.reduce(0) { $0 + count($1) }
        }
    }

    func appear(in text: String) -> Bool {
        let text = Self.plain(text)
        return phrases.contains { text.contains($0) }
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).split { $0.isWhitespace || $0 == "_" }.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
    }
}

extension ConversionError {
    static let badAreas = ConversionError("those boxes don't fit this PDF")
    static let oneAtATime = ConversionError("only one PDF at a time can be blacked out. Drop just one")
    static let notClean = ConversionError("I couldn't be sure that everything under the boxes is gone, so nothing was saved")
}
