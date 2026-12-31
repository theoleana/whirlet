import ConverterCore
import Foundation

/// Smaller or larger words, for converters that make PDFs from text.
public enum TextSize {
    public static func setting(_ title: String, note: String? = nil) -> ConverterSetting {
        ConverterSetting(id: "text-size", title: title, choices: [.init("small", "Small", "85%"), .init("standard", "Standard", "100%"), .init("large", "Large", "125%")], usual: "standard", note: note)
    }

    /// The same page with everything on it in that size. The paper and its margins stay.
    public static func apply(_ choice: String, to html: String) -> String {
        guard let zoom = ["small": "0.85", "large": "1.25"][choice] else { return html }
        let style = "<style>body { zoom: \(zoom) }</style>"
        guard let end = html.range(of: "</head>", options: .caseInsensitive) else { return style + html }
        return html.replacingCharacters(in: end.lowerBound..<end.lowerBound, with: style)
    }
}
