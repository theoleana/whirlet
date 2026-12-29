import ConverterCore
import Foundation
import PDFKit
import PDFSupport

/// Fills in one PDF: its own form fields, and words typed anywhere else on the pages.
struct Fill: FileConverter {
    let info = ConverterInfo(
        id: "pdf-fill",
        option: WheelOption(id: "fill", title: "Fill in", symbol: "character.cursor.ibeam", order: 248, failureTitle: "Couldn't fill in {files}", group: .tools),
        accepts: ["pdf"], produces: ["pdf"], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError.onePDFToFill }
        _ = try PDFSupport.open(files[0])  // Refuses locked and damaged ones before the window opens.
        return .filling(of: files[0], hint: "Your original stays as it is.")
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let filling = try job.filling(), document = try Stamp.open(file)
        guard filling.problem(pageCount: document.pageCount) == nil else { throw ConversionError.badFields }
        for field in filling.fields {
            guard let notes = document.page(at: field.page)?.annotations, notes.indices.contains(field.place), notes[field.place].type == "Widget" else { throw ConversionError.badFields }
            let note = notes[field.place]
            switch field.value {
            case .text(let text): note.widgetStringValue = text
            case .isOn(let isOn): note.buttonWidgetState = isOn ? .onState : .offState
            }
        }
        let texts = Dictionary(grouping: filling.texts, by: \.area.index)
        let data = try Stamp.add(to: document, job: job, "Filling in the PDF") { index, view in
            { context in
                for text in texts[index] ?? [] {
                    let rect = text.area.rect
                    TypedText.draw(text.text, in: CGRect(x: rect.minX * view.size.width, y: (1 - rect.maxY) * view.size.height, width: rect.width * view.size.width, height: rect.height * view.size.height), context)
                }
            }
        }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) filled in", type: "pdf"), note: Self.isForAdobe(data) ? "This form was made for Adobe Reader, which may not show what you filled in" : nil)
    }

    /// Such forms keep a second copy of everything, in a format that only Adobe's programs read.
    private static func isForAdobe(_ data: Data) -> Bool {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), let catalog = document.catalog else { return false }
        var form: CGPDFDictionaryRef?, xfa: CGPDFObjectRef?
        return withExtendedLifetime(document) { CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form) && form.map { CGPDFDictionaryGetObject($0, "XFA", &xfa) } == true }
    }
}

extension ConversionError {
    static let onePDFToFill = ConversionError("only one PDF at a time can be filled in. Drop just one")
    static let badFields = ConversionError("this PDF's fields aren't where they were. Drop it again")
}
