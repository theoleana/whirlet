import ConverterCore
import Foundation

public let converters: [any Converter] = [CompressOffice()]

/// Makes Word and PowerPoint files smaller by shrinking the pictures inside. Everything else is copied over untouched.
struct CompressOffice: FileConverter {
    let info = ConverterInfo(
        id: "compress-office",
        // The same slice as for PDFs, so it must match the one in CompressPDF exactly.
        option: WheelOption(id: "compress", title: "Compress", symbol: "arrow.down.right.and.arrow.up.left", order: 200,
                            failureTitle: "Couldn't make {files} smaller", group: .tools),
        accepts: ["docx", "pptx"], produces: ["docx", "pptx"],
        settings: [ConverterSetting(id: "quality", title: "Compress Office files", choices: [
            .init("smaller", "Smaller", "up to 1200 pixels"), .init("standard", "Standard", "up to 2000 pixels"), .init("sharper", "Sharper", "up to 3000 pixels"),
        ], usual: "standard", note: "For the pictures inside. Nothing else changes.")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let original = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !original.isEmpty else { throw ConversionError.empty }
        // Office wraps files that have a password in its older container.
        if original.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw ConversionError.passwordProtected }
        var archive = try Archive(original)
        guard archive.contains("[Content_Types].xml") else { throw ConversionError.damaged }
        if archive.names.contains(where: { $0.hasPrefix("_xmlsignatures/") }) { throw ConversionError.signed }

        let count = try OfficePictures.shrink(in: &archive, to: OfficePictures.sizes[job.setting("quality")] ?? OfficePictures.usual, job: job)
        guard count > 0 else { throw ConversionError.nothingToShrink }
        let smaller = try archive.data()
        // A saving under 3% isn't worth a second file.
        guard Double(smaller.count) < Double(original.count) * 0.97 else { throw ConversionError.nothingToShrink }
        guard try Archive(smaller).names.count == archive.names.count else { throw ConversionError.damaged }
        let type = file.pathExtension.lowercased()
        let url = try job.save(smaller, in: file.deletingLastPathComponent(), name: "\(file.baseName) compressed", type: type)
        return Output(url: url, note: "\(size(original.count)) → \(size(smaller.count))")
    }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static let nothingToShrink = ConversionError.nothingToDo("its pictures are already about as small as they get, so nothing was saved")
    static let signed = ConversionError("it has a digital signature, which changing it would break")
}
