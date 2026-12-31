import ConverterCore
import Foundation
import WebPDF

public let converters: [any Converter] = [TextToPDF()]

/// Text, Markdown, web pages and CSV, printed with the system's web engine.
struct TextToPDF: FileConverter {
    let info = ConverterInfo(
        id: "text-to-pdf", option: .pdf,
        accepts: ["txt", "text", "md", "markdown", "html", "htm", "csv"], produces: ["pdf"],
        settings: [TextSize.setting("Text size", note: "For text and Markdown files.")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let folder = file.deletingLastPathComponent()
        let size = job.setting("text-size"), pdf: Data
        switch file.pathExtension.lowercased() {
        case "md", "markdown": pdf = try WebRenderer.pdf(TextSize.apply(size, to: TextDocuments.markdown(file)), folder: folder, job: job)
        case "html", "htm": pdf = try WebRenderer.pdf(TextDocuments.html(file), folder: folder, job: job)
        case "csv":
            let table = try TextDocuments.csv(file)
            pdf = try WebRenderer.pdf(table.html, folder: nil, landscape: table.isWide, job: job)
        default: pdf = try WebRenderer.pdf(TextSize.apply(size, to: TextDocuments.plainText(file)), folder: nil, job: job)
        }
        return Output(url: try job.save(pdf, beside: file, type: "pdf"))
    }
}
