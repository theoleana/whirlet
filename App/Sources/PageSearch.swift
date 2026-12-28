import ConverterCore
import Foundation
import PDFKit

/// Finds words on the pages of a PDF, to cover them. It would rather find too much than too little: capitals, accents and hyphens
/// don't matter, and a match may run over the end of a line.
enum PageSearch {
    struct Result {
        var matches = 0
        /// One for each line that a match touches.
        var areas: [PageArea] = []
        /// Pages without text, such as scans, where nothing can be found.
        var unreadable = 0
        var pageCount = 0
    }

    static func run(_ typed: String, in document: PDFDocument, isStopped: () -> Bool) -> Result {
        var result = Result(pageCount: document.pageCount)
        let wanted = Plain(typed).text.trimmingCharacters(in: .whitespaces)
        for index in 0..<document.pageCount where !isStopped() {
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let text = page.string ?? ""
                guard text.contains(where: { !$0.isWhitespace }) else { return result.unreadable += 1 }
                guard !wanted.isEmpty else { return }
                let plain = Plain(text), box = page.bounds(for: .cropBox)
                var from = plain.text.startIndex
                while let found = plain.text.range(of: wanted, options: .literal, range: from..<plain.text.endIndex) {
                    from = found.upperBound
                    guard let selection = page.selection(for: plain.source(of: found)) else { continue }
                    let lines = selection.selectionsByLine().map { $0.bounds(for: page) }.filter { $0.width > 0 && $0.height > 0 }
                    // A little larger than the letters, so that no edge peeks out.
                    let areas = lines.compactMap { PageArea(index: index, pageRect: $0.insetBy(dx: -1, dy: -1), box: box, rotation: page.rotation).onPage }
                    if !areas.isEmpty { result.matches += 1 }
                    result.areas += areas
                }
            }
        }
        return result
    }

    /// Text without capitals, accents, joined letters, hyphens and line ends, which still knows where each letter came from.
    struct Plain {
        private(set) var text = ""
        /// For each UTF-16 unit of `text`, the place in the original.
        private var places: [NSRange] = []

        init(_ original: String) {
            var place = 0, units: [UInt16] = [], skipsSpace = false
            for character in original {
                let range = NSRange(location: place, length: character.utf16.count)
                place += range.length
                if character.isWhitespace {
                    if !skipsSpace, let last = units.last, last != 32 {
                        units.append(32)
                        places.append(range)
                    }
                    continue
                }
                if "-\u{AD}\u{2010}\u{2011}".contains(character) {
                    // "Smi-" and "th" on the next line belong together; "a - b" keeps its space from before.
                    skipsSpace = units.last != 32
                    continue
                }
                skipsSpace = false
                let simple = String(character).decomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                for unit in simple.utf16 {
                    units.append(unit)
                    places.append(range)
                }
            }
            text = String(decoding: units, as: UTF16.self)
        }

        func source(of range: Range<String.Index>) -> NSRange {
            let first = places[range.lowerBound.utf16Offset(in: text)], last = places[range.upperBound.utf16Offset(in: text) - 1]
            return NSRange(location: first.location, length: last.location + last.length - first.location)
        }
    }
}
