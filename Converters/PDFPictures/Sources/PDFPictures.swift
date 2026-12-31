import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [PDFPictures()]

/// Saves the pictures inside a PDF, each at its own full size.
struct PDFPictures: FileConverter {
    let info = ConverterInfo(
        id: "pdf-pictures",
        option: WheelOption(id: "pictures", title: "Pictures", symbol: "photo.on.rectangle.angled", order: 380,
                            failureTitle: "Couldn't take the pictures out of {files}",
                            // The same group as in Highlights. Convert has no room for more.
                            group: WheelGroup(id: "extract", title: "Take out", symbol: "tray.and.arrow.up", order: 150)),
        accepts: ["pdf"], produces: ["jpg", "png"],
        settings: [ConverterSetting(id: "which", title: "Pictures from PDFs", choices: [
            .init("all", "All", "also icons and logos"), .init("large", "Larger ones", "from 200 pixels"),
        ], usual: "all", note: "Counts the shorter side of a picture.")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let all = try PictureFinder.find(in: document, job: job)
        guard !all.isEmpty else { throw ConversionError.noPictures }
        let found = job.setting("which") == "large" ? all.filter { $0.shorterSide >= 200 } : all
        guard !found.isEmpty else { throw ConversionError.onlySmallPictures }
        let folder = file.deletingLastPathComponent()

        if found.count == 1 {
            guard let picture = found[0].read() else { throw ConversionError.unreadablePictures }
            return Output(url: try job.save(picture.data, in: folder, name: "\(file.baseName) picture", type: picture.type))
        }

        let digits = String(document.pageCount).count
        var skipped = 0
        var output = try job.saveFolder(in: folder, name: "\(file.baseName) pictures") { save in
            var seen = Set<Data>(), onPage: [Int: Int] = [:], saved = 0
            skipped = 0
            for (index, item) in found.enumerated() {
                if job.isCancelled { throw ConversionError.cancelled }
                job.report(Double(index) / Double(found.count), "Saving the pictures")
                try autoreleasepool {
                    guard let picture = item.read() else { skipped += 1; return }
                    // Some programs store the same logo again for every page.
                    guard seen.insert(picture.fingerprint).inserted else { return }
                    onPage[item.page, default: 0] += 1
                    try save(picture.data, "page \(String(format: "%0\(digits)d", item.page)) picture \(onPage[item.page]!)", picture.type)
                    saved += 1
                }
            }
            if saved == 0 { throw ConversionError.unreadablePictures }
        }
        if skipped > 0 { output.note = "\(skipped) \(skipped == 1 ? "picture" : "pictures") couldn't be read" }
        return output
    }
}

extension ConversionError {
    static let noPictures = ConversionError("it has no pictures in it. Drawn charts and diagrams don't count; use PNG for those")
    static let onlySmallPictures = ConversionError("it only has small pictures, and Settings leaves those out")
    static let unreadablePictures = ConversionError("its pictures are stored in a way I can't read. Use PNG to save whole pages instead")
}
