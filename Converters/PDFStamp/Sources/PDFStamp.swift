import ConverterCore
import Foundation

public let converters: [any Converter] = [PageNumbers(), Watermark(), Sign(), Fill()]

struct PageNumbers: FileConverter {
    let info = ConverterInfo(
        id: "pdf-page-numbers",
        option: WheelOption(id: "page-numbers", title: "Numbers", symbol: "number", order: 330,
                            failureTitle: "Couldn't number the pages of {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try Stamp.open(file)
        let place = try NumberPlace.best(for: document, job: job)
        let data = try Stamp.add(to: document, job: job, "Adding page numbers") { index, view in
            NumberMark(number: index + 1, place: place.place, isOnDark: place.isDark[index], size: view.size).draw
        }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) numbered", type: "pdf"))
    }
}

struct Watermark: FileConverter {
    let info = ConverterInfo(
        id: "pdf-watermark",
        option: WheelOption(id: "watermark", title: "Watermark", symbol: "drop.halffull", order: 235,
                            failureTitle: "Couldn't add a watermark to {files}", group: .tools),
        accepts: ["pdf"], produces: ["pdf"])

    func input(for files: [URL]) throws -> InputRequest? {
        .text(title: "Add a watermark", hint: "These words go across every page, large and see-through.", placeholder: "Draft", button: "Add Watermark")
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let words = try job.text()
        let document = try Stamp.open(file)
        let data = try Stamp.add(to: document, job: job, "Adding the watermark") { _, view in WatermarkMark(words, on: view.size).draw }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) watermarked", type: "pdf"))
    }
}
