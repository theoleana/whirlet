import ConverterCore
import Foundation

/// One slice of the wheel. To offer another format, add another entry to `all`.
struct Segment {
    let title: String
    let symbol: String  // SF Symbols name
    let convert: (URL) throws -> URL

    static let all: [Segment] = [
        Segment(title: "PDF", symbol: "doc.richtext", convert: ImageToPDF.convert),
    ]
}
