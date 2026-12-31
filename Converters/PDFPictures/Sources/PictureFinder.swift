import ConverterCore
import CryptoKit
import Foundation
import PDFKit

/// A picture as it is stored in the PDF.
struct FoundPicture {
    /// Counted from 1: the first page that has it.
    let page: Int
    let stream: CGPDFStreamRef
    /// In pixels.
    let shorterSide: Int

    struct Saved {
        let data: Data
        let type: String
        let fingerprint: Data
    }

    /// Nil if it is stored in a way that isn't understood.
    func read() -> Saved? {
        guard let result = PictureReader(stream)?.read() else { return nil }
        return Saved(data: result.data, type: result.type, fingerprint: Data(SHA256.hash(data: result.data)))
    }
}

/// Lists the pictures of every page, in order, also those inside grouped drawings.
enum PictureFinder {
    /// Smaller ones are bullets, lines and shadows.
    static let smallestSide = 16, smallestArea = 2_500

    static func find(in document: PDFDocument, job: Job) throws -> [FoundPicture] {
        var pictures: [FoundPicture] = [], seen = Set<CGPDFStreamRef>()
        for index in 0..<document.pageCount {
            if job.isCancelled { throw ConversionError.cancelled }
            guard let page = document.page(at: index)?.pageRef else { throw ConversionError.damaged }
            // A page may inherit its resources from the group of pages that it belongs to.
            var holder = page.dictionary, resources: CGPDFDictionaryRef?
            for _ in 0..<32 {
                guard let current = holder, !CGPDFDictionaryGetDictionary(current, "Resources", &resources) else { break }
                holder = current.dictionary("Parent")
            }
            if let resources { look(in: resources, page: index + 1, depth: 0, &seen, &pictures) }
        }
        return pictures
    }

    private static func look(in resources: CGPDFDictionaryRef, page: Int, depth: Int, _ seen: inout Set<CGPDFStreamRef>, _ pictures: inout [FoundPicture]) {
        guard depth < 8, let objects = resources.dictionary("XObject") else { return }
        var streams: [(name: String, stream: CGPDFStreamRef)] = []
        CGPDFDictionaryApplyBlock(objects, { key, object, _ in
            var stream: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream { streams.append((String(cString: key), stream)) }
            return true
        }, nil)
        // "Im2" before "Im10".
        for (_, stream) in streams.sorted(by: { $0.name.compare($1.name, options: .numeric) == .orderedAscending }) {
            guard let values = CGPDFStreamGetDictionary(stream), seen.insert(stream).inserted else { continue }
            switch values.name("Subtype") {
            case "Image":
                let width = values.integer("Width") ?? 0, height = values.integer("Height") ?? 0
                if min(width, height) >= smallestSide, width * height >= smallestArea { pictures.append(FoundPicture(page: page, stream: stream, shorterSide: min(width, height))) }
            case "Form":
                if let inner = values.dictionary("Resources") { look(in: inner, page: page, depth: depth + 1, &seen, &pictures) }
            default: break
            }
        }
    }
}

extension CGPDFDictionaryRef {
    func dictionary(_ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(self, key, &value) ? value : nil
    }

    func array(_ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(self, key, &value) ? value : nil
    }

    func stream(_ key: String) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        return CGPDFDictionaryGetStream(self, key, &value) ? value : nil
    }

    func object(_ key: String) -> CGPDFObjectRef? {
        var value: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(self, key, &value) ? value : nil
    }

    func name(_ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(self, key, &value) ? value.map { String(cString: $0) } : nil
    }

    func integer(_ key: String) -> Int? {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(self, key, &value) ? value : nil
    }

    func isTrue(_ key: String) -> Bool {
        var value: CGPDFBoolean = 0
        return CGPDFDictionaryGetBoolean(self, key, &value) && value != 0
    }
}
