import ConverterCore
import Foundation

public let converters: [any Converter] = [PDFToWord(), PDFToMarkdown(), PDFToExcel()]

struct PDFToWord: FileConverter {
    let info = ConverterInfo(
        id: "pdf-to-word",
        option: WheelOption(id: "word", title: "Word", symbol: "doc.text", order: 350, makes: "docx"),
        accepts: ["pdf"], produces: ["docx"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try DocumentReader.read(file, job: job)
        return Output(url: try job.save(try WordWriter.data(document), beside: file, type: "docx"), note: "Check tables and unusual layouts")
    }
}

/// One .md file, or a folder with the .md file and its pictures.
struct PDFToMarkdown: FileConverter {
    let info = ConverterInfo(
        id: "pdf-to-markdown",
        option: WheelOption(id: "markdown", title: "Markdown", symbol: "number.square", order: 360, makes: "md"),
        accepts: ["pdf"], produces: ["md", "png", "jpg"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try DocumentReader.read(file, job: job)
        let pictures = document.blocks.compactMap { block -> Picture? in if case .picture(let picture) = block { return picture } else { return nil } }
        guard !pictures.isEmpty else {
            return Output(url: try job.save(Data(MarkdownWriter.text(document, pictures: []).utf8), beside: file, type: "md"))
        }
        let names = pictures.indices.map { "\(file.baseName) picture \($0 + 1)" }
        var output = try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) markdown") { save in
            for (name, picture) in zip(names, pictures) { try save(picture.data, name, picture.type) }
            let links = zip(names, pictures).map { "\($0).\($1.type)" }
            try save(Data(MarkdownWriter.text(document, pictures: links).utf8), file.baseName, "md")
        }
        output.note = "The text and \(pictures.count) \(pictures.count == 1 ? "picture" : "pictures")"
        return output
    }
}
