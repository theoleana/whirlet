import CoreGraphics
import CoreText
import Foundation

public struct FillQuestion: Sendable {
    public let file: URL
}

extension InputRequest {
    /// Shows the pages of one PDF, to fill in its form fields and to type anywhere else. `job.filling()` has what was typed.
    ///
    /// Refuse several, locked and damaged PDFs in `input(for:)`, before the window opens.
    public static func filling(of file: URL, title: String = "Fill in", hint: String? = nil, button: String = "Save a Copy") -> InputRequest {
        var request = InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil })
        request.filling = FillQuestion(file: file)
        return request
    }
}

/// Words that were typed on a page, outside of any form field. One line.
public struct TypedText: Equatable, Sendable {
    /// As wide and high as the words, so drawing them to fill it gives their size.
    public let area: PageArea
    public let text: String

    public init(area: PageArea, text: String) {
        self.area = area
        self.text = text
    }

    private static let below: CGFloat = 0.27, height: CGFloat = 1.2

    private static func line(_ text: String) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, 100, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]))
    }

    /// How much room words take in letters of this size, in points.
    public static func size(_ text: String, letters: CGFloat) -> CGSize {
        CGSize(width: max(CTLineGetTypographicBounds(line(text), nil, nil, nil) / 100, 0.1) * letters, height: height * letters)
    }

    /// Fills `rect` with the words. For a context whose y points up.
    public static func draw(_ text: String, in rect: CGRect, _ context: CGContext) {
        let natural = size(text, letters: 100)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / natural.width, y: rect.height / natural.height)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 0, y: below * 100)
        CTLineDraw(line(text), context)
        context.restoreGState()
    }
}

/// What was filled in. It may be private: printing, logging or dumping it shows nothing of it.
public struct Filling: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public struct Field: Equatable, Sendable {
        public enum Value: Equatable, Sendable {
            case text(String)
            /// A tick box or a round button.
            case isOn(Bool)
        }

        /// Counted from 0.
        public let page: Int
        /// Among all annotations of that page, counted from 0.
        public let place: Int
        public let value: Value

        public init(page: Int, place: Int, value: Value) {
            self.page = page
            self.place = place
            self.value = value
        }
    }

    public let texts: [TypedText]
    /// Only the ones that were changed.
    public let fields: [Field]

    public init(texts: [TypedText] = [], fields: [Field] = []) {
        self.texts = texts
        self.fields = fields
    }

    public var description: String { "Filling" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// What is wrong with it, or nil. Leave out `pageCount` if it isn't known.
    public func problem(pageCount: Int? = nil) -> String? {
        if texts.isEmpty, fields.isEmpty { return "nothing was filled in" }
        if fields.contains(where: { $0.page < 0 || $0.page >= pageCount ?? .max || $0.place < 0 }) { return "a field isn't on a page" }
        if texts.contains(where: { $0.text.isEmpty }) { return "a text is empty" }
        return texts.isEmpty ? nil : PageArea.problem(texts.map(\.area), pageCount: pageCount)
    }
}

extension ConversionError {
    public static let noFilling = ConversionError("it needs something to fill in")
}
