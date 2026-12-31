import ConverterCore
import Foundation
import ImageIO

/// A copy without the place it was taken. Nothing else changes: same type, same picture, same date and camera.
struct NoLocation: FileConverter {
    let info = ConverterInfo(
        id: "no-location", option: WheelOption(id: "no-location", title: "No location", symbol: "location.slash", order: 240,
                                               failureTitle: "Couldn't remove the location from {files}", group: .privacy),
        // Only types whose result can be checked.
        accepts: ["jpg", "jpeg", "jpe", "heic", "heif", "png", "tif", "tiff", "webp"], produces: ["jpg", "jpeg", "jpe", "heic", "heif", "png", "tif", "tiff", "webp"],
        tools: [Self.webpmux])

    static let webpmux = Tool.bundled(folder: "Photos", name: "cwebp", path: "libwebp-1.6.0-mac-arm64/bin/webpmux")

    func convert(_ file: URL, job: Job) throws -> Output {
        _ = try Photo(file, format: .png)  // Refuses damaged files.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let type = CGImageSourceGetType(source) as String? else { throw ConversionError.damaged }
        guard Self.hasLocation(source) else { throw ConversionError.noLocation }

        let result: Data
        switch type {
        case "public.jpeg", "public.heic", "public.heif": result = try withoutTouchingPixels(source, type)
        case "public.png", "public.tiff": result = try rewritten(source, type)
        case "org.webmproject.webp": result = try strippedWebP(file, job)
        default: throw ConversionError.unsupported
        }
        // This is about privacy, so look again instead of trusting the steps above.
        guard let check = CGImageSourceCreateWithData(result as CFData, nil), CGImageSourceGetCount(check) == CGImageSourceGetCount(source),
              CGImageSourceCreateImageAtIndex(check, 0, nil) != nil, !Self.hasLocation(check) else { throw ConversionError.locationStays }
        return Output(url: try job.save(result, in: file.deletingLastPathComponent(), name: "\(file.baseName) no location", type: file.pathExtension.lowercased()),
                      note: type == "org.webmproject.webp" ? "The date and camera are gone too." : nil)
    }

    /// Changes only the information stored beside the picture.
    /// (macOS has a "leave out GPS" switch for this, but it does nothing for HEIC and loses a JPG's date and rotation.)
    private func withoutTouchingPixels(_ source: CGImageSource, _ type: String) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil),
              CGImageDestinationCopyImageSource(destination, source, [
                  kCGImageDestinationMetadata: Self.cleaned(source, 0), kCGImageDestinationMergeMetadata: false,
              ] as CFDictionary, nil) else { throw ConversionError.locationStays }
        return data as Data
    }

    /// For types that lose nothing when written again.
    private func rewritten(_ source: CGImageSource, _ type: String) throws -> Data {
        let data = NSMutableData(), count = CGImageSourceGetCount(source)
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, count, nil) else { throw ConversionError.photoFailed }
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw ConversionError.damaged }
            // A TIFF takes its rotation only from here.
            let turn = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyOrientation]
            let rotation = turn.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
            CGImageDestinationAddImageAndMetadata(destination, image, Self.cleaned(source, index), rotation)
        }
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.photoFailed }
        return data as Data
    }

    private func strippedWebP(_ file: URL, _ job: Job) throws -> Data {
        try job.withTemporaryFolder { folder in
            var input = file
            for part in ["exif", "xmp"] {
                let result = folder.appendingPathComponent("\(part).webp")
                // It fails if there is no such part, and then there is nothing to do.
                if try job.run(Self.webpmux.locate(), ["-strip", part, input.path, "-o", result.path], timeout: 60).status == 0 { input = result }
            }
            return try Data(contentsOf: input)
        }
    }

    // MARK: What counts as location

    private static func isLocation(_ path: String) -> Bool {
        path.contains(":GPS") || ["photoshop:City", "photoshop:State", "photoshop:Country", "Iptc4xmpCore:Location", "Iptc4xmpCore:CountryCode",
                                  "Iptc4xmpExt:LocationShown", "Iptc4xmpExt:LocationCreated"].contains(path)
    }

    private static func paths(_ metadata: CGImageMetadata) -> [String] {
        (CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []).compactMap { tag in
            guard let prefix = CGImageMetadataTagCopyPrefix(tag), let name = CGImageMetadataTagCopyName(tag) else { return nil }
            return "\(prefix):\(name)"
        }
    }

    static func hasLocation(_ source: CGImageSource) -> Bool {
        (0..<CGImageSourceGetCount(source)).contains { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty { return true }
            return CGImageSourceCopyMetadataAtIndex(source, index, nil).map { paths($0).contains(where: isLocation) } ?? false
        }
    }

    private static func cleaned(_ source: CGImageSource, _ index: Int) -> CGMutableImageMetadata {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil).flatMap(CGImageMetadataCreateMutableCopy) else { return CGImageMetadataCreateMutable() }
        for path in paths(metadata) where isLocation(path) { CGImageMetadataRemoveTagWithPath(metadata, nil, path as CFString) }
        return metadata
    }
}

extension ConversionError {
    static let noLocation = ConversionError.nothingToDo("it has no location in it, so it's fine to share as it is")
    static let locationStays = ConversionError("the location couldn't be removed, so nothing was saved")
}
