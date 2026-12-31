import ConverterCore
import Foundation

public let converters: [any Converter] = [PageNumbers(), Watermark(), Sign(), Fill()]

struct PageNumbers: FileConverter {
    let info = ConverterInfo(
        id: "pdf-page-numbers",
        option: WheelOption(id: "page-numbers", title: "Numbers", symbol: "number", order: 330,
                            failureTitle: "Couldn't number the pages of {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"], settings: [
            ConverterSetting(id: "place", title: "Where page numbers go", choices: [
                .init("free", "Automatic", "wherever is free"), .init("centre", "Middle", "at the bottom"), .init("right", "Right", "at the bottom"), .init("top", "Top right", "in the corner"),
            ], usual: "free"),
            ConverterSetting(id: "style", title: "Style", choices: [.init("number", "Number", "3"), .init("total", "With the total", "3 of 12")], usual: "number"),
            ConverterSetting(id: "first", title: "First page", choices: [.init("on", "Numbered", "starts with 1"), .init("off", "Left out", "for a cover")], usual: "on"),
        ])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try Stamp.open(file)
        let places: [String: NumberMark.Place] = ["centre": .centre, "right": .right, "top": .topRight]
        let withTotal = job.setting("style") == "total", count = document.pageCount, skipsFirst = job.setting("first") == "off" && count > 1
        let place = try NumberPlace.best(for: document, of: places[job.setting("place")].map { [$0] } ?? NumberMark.Place.allCases, withTotal: withTotal, job: job)
        let data = try Stamp.add(to: document, job: job, "Adding page numbers") { index, view in
            if skipsFirst, index == 0 { return { _ in } }
            return NumberMark(words: withTotal ? "\(index + 1) of \(count)" : "\(index + 1)", place: place.place, isOnDark: place.isDark[index], size: view.size).draw
        }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) numbered", type: "pdf"))
    }
}

struct Watermark: FileConverter {
    let info = ConverterInfo(
        id: "pdf-watermark",
        option: WheelOption(id: "watermark", title: "Watermark", symbol: "drop.halffull", order: 235,
                            failureTitle: "Couldn't add a watermark to {files}", group: .tools),
        accepts: ["pdf"], produces: ["pdf"], settings: [
            ConverterSetting(id: "strength", title: "Watermark strength", choices: [.init("light", "Light", "15%"), .init("standard", "Standard", "28%"), .init("strong", "Strong", "50%")], usual: "standard"),
            ConverterSetting(id: "colour", title: "Watermark colour", choices: [.init("grey", "Grey", "neutral"), .init("red", "Red", "stands out"), .init("blue", "Blue", "like ink")], usual: "grey"),
        ])

    func input(for files: [URL]) throws -> InputRequest? {
        .text(title: "Add a watermark", hint: "These words go across every page, large and see-through.", placeholder: "Draft", button: "Add Watermark")
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let words = try job.text(), strength = job.setting("strength"), colour = job.setting("colour")
        let document = try Stamp.open(file)
        let data = try Stamp.add(to: document, job: job, "Adding the watermark") { _, view in
            WatermarkMark(words, on: view.size, strength: strength, colour: colour).draw
        }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) watermarked", type: "pdf"))
    }
}
