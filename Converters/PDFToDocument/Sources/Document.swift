import CoreGraphics
import Foundation

/// A stretch of text in one style.
struct Run: Equatable {
    var text: String
    var bold = false
    var italic = false
    var link: URL?
}

/// What a PDF says, freed from its pages. The Word and Markdown writers both start from this.
enum Block: Equatable {
    case heading(Int, [Run])
    case paragraph([Run], centred: Bool)
    /// `number` is nil for a bullet.
    case item(level: Int, number: Int?, [Run])
    case code([String])
    case table([[[Run]]])
    case picture(Picture)
    /// Between the slides of a presentation.
    case pageBreak
}

struct Picture: Equatable {
    let data: Data
    /// "png" or "jpg".
    let type: String
    /// In points, as shown on the page.
    let size: CGSize
}

struct Document {
    var blocks: [Block]
    /// Of the first page, as shown.
    var paper: CGSize
    var bodySize: CGFloat
    var bodyFont: String

    var hasText: Bool {
        blocks.contains { if case .picture = $0 { return false } else if case .pageBreak = $0 { return false } else { return true } }
    }
}

extension [Run] {
    var text: String { map(\.text).joined() }

    /// Joins neighbours of the same style.
    var tidied: [Run] {
        var result: [Run] = []
        for run in self where !run.text.isEmpty {
            if let last = result.last, last.bold == run.bold, last.italic == run.italic, last.link == run.link {
                result[result.count - 1].text += run.text
            } else { result.append(run) }
        }
        return result
    }
}
