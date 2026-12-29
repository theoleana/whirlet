import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [EditPages()]

/// Deletes, turns and reorders the pages of one PDF, as chosen in the page window.
struct EditPages: FileConverter {
    let info = ConverterInfo(
        id: "edit-pages",
        option: WheelOption(id: "edit-pages", title: "Edit pages", symbol: "rectangle.on.rectangle.angled", order: 290,
                            failureTitle: "Couldn't change the pages of {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError.oneAtATime }
        _ = try PDFSupport.open(files[0])  // Refuses locked and damaged ones before the window opens.
        return .pages(of: files[0], title: "Edit pages", hint: "Your original stays as it is.")
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        // The finished document: which old pages, in which order, and how far each is turned to the right.
        let choice = try job.pages()
        let document = try PDFSupport.open(file)
        let count = document.pageCount
        guard PageQuestion.problem(choice, pageCount: count) == nil else { throw ConversionError.badPageChoice }
        guard choice != (0..<count).map({ PageChoice(index: $0) }) else { throw ConversionError.nothingChanged }

        let targets = Targets(of: document)
        let old = try (0..<count).map { index -> PDFPage in
            guard let page = document.page(at: index) else { throw ConversionError.damaged }
            return page
        }
        for page in choice where page.turn != 0 { old[page.index].rotation = (old[page.index].rotation + page.turn) % 360 }
        let kept = Set(choice.map(\.index))
        for index in (0..<count).reversed() where !kept.contains(index) { document.removePage(at: index) }
        for (place, index) in choice.map(\.index).enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            let now = document.index(for: old[index])
            guard now != place else { continue }
            document.removePage(at: now)
            document.insert(old[index], at: place)
        }
        targets.restore(in: document, pages: old, kept: kept)

        guard let data = document.dataRepresentation(), PDFDocument(data: data)?.pageCount == choice.count else { throw ConversionError.renderFailed }
        if job.isCancelled { throw ConversionError.cancelled }
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) edited", type: "pdf")
        return Output(url: url, note: choice.count < count ? "\(choice.count) of \(count) pages kept" : nil)
    }
}

/// Where links and the table of contents point. A target forgets its page once that leaves the document, even for a moment,
/// so they are looked up before pages move and set again afterwards.
private struct Targets {
    private struct Place { let page: Int, point: CGPoint }
    private var links: [(note: PDFAnnotation, holder: Int, place: Place)] = []
    private var entries: [(item: PDFOutline, place: Place)] = []
    private let outline: PDFOutline?

    init(of document: PDFDocument) {
        func place(_ destination: PDFDestination?) -> Place? {
            guard let destination, let page = destination.page else { return nil }
            let index = document.index(for: page)
            return index == NSNotFound ? nil : Place(page: index, point: destination.point)
        }
        outline = document.outlineRoot
        for index in 0..<document.pageCount {
            for note in document.page(at: index)?.annotations ?? [] {
                if let place = place((note.action as? PDFActionGoTo)?.destination ?? note.destination) { links.append((note, index, place)) }
            }
        }
        var found: [(PDFOutline, Place)] = []
        func collect(_ item: PDFOutline) {
            if let place = place(item.destination ?? (item.action as? PDFActionGoTo)?.destination) { found.append((item, place)) }
            for index in 0..<item.numberOfChildren { item.child(at: index).map(collect) }
        }
        outline.map(collect)
        entries = found.map { (item: $0.0, place: $0.1) }
    }

    func restore(in document: PDFDocument, pages: [PDFPage], kept: Set<Int>) {
        for (note, holder, place) in links where kept.contains(holder) {
            // A link to a deleted page would lead nowhere.
            if kept.contains(place.page) { note.action = PDFActionGoTo(destination: PDFDestination(page: pages[place.page], at: place.point)) } else { pages[holder].removeAnnotation(note) }
        }
        // From the inside out, so that a chapter with a deleted first page hands its remaining sections up.
        for (item, place) in entries.reversed() {
            if kept.contains(place.page) {
                item.action = PDFActionGoTo(destination: PDFDestination(page: pages[place.page], at: place.point))
            } else if let parent = item.parent {
                let children = (0..<item.numberOfChildren).compactMap { item.child(at: $0) }, at = item.index
                children.forEach { $0.removeFromParent() }
                item.removeFromParent()
                for (offset, child) in children.enumerated() { parent.insertChild(child, at: at + offset) }
            }
        }
        document.outlineRoot = outline.flatMap { $0.numberOfChildren > 0 ? $0 : nil }
    }
}

extension ConversionError {
    static let nothingChanged = ConversionError("you didn't change any pages, so nothing was saved")
    static let badPageChoice = ConversionError("those pages don't fit this PDF")
    static let oneAtATime = ConversionError("their pages can only be edited one PDF at a time. Drop just one")
}
