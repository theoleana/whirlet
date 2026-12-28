import AppKit

/// What a PDF says about one of its fonts. PDFKit swaps fonts that aren't on this Mac for others and forgets
/// their names, and with them what was bold, italic or code.
final class PDFFont {
    let name: String
    let bold: Bool, italic: Bool, mono: Bool
    /// The code of each letter takes two bytes.
    private let isWide: Bool
    private var widths: [Int: CGFloat] = [:]
    private var usual: CGFloat

    init(_ font: CGPDFDictionaryRef) {
        func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
            var value: UnsafePointer<CChar>?
            return CGPDFDictionaryGetName(dictionary, key, &value) ? value.map { String(cString: $0) } : nil
        }
        func number(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGFloat? {
            var value: CGFloat = 0
            return CGPDFDictionaryGetNumber(dictionary, key, &value) ? value : nil
        }
        func dictionary(_ parent: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
            var value: CGPDFDictionaryRef?
            return CGPDFDictionaryGetDictionary(parent, key, &value) ? value : nil
        }
        isWide = text(font, "Subtype") == "Type0"
        var details = font, array: CGPDFArrayRef?
        if isWide, CGPDFDictionaryGetArray(font, "DescendantFonts", &array), let array {
            var inner: CGPDFDictionaryRef?
            if CGPDFArrayGetDictionary(array, 0, &inner), let inner { details = inner }
        }
        let descriptor = dictionary(details, "FontDescriptor")
        var name = text(font, "BaseFont") ?? ""
        if name.count > 7, name.dropFirst(6).first == "+" { name = String(name.dropFirst(7)) }
        self.name = name
        let flags = descriptor.flatMap { number($0, "Flags") }.map { Int($0) } ?? 0, low = name.lowercased()
        bold = flags & 0x40000 != 0 || (descriptor.flatMap { number($0, "StemV") } ?? 0) > 1000
            || ["bold", "black", "heavy", "cmbx", "-demi", "cmssbx"].contains { low.contains($0) }
        italic = flags & 0x40 != 0 || ["italic", "oblique", "cmti", "cmsl"].contains { low.contains($0) }
        mono = ["courier", "mono", "menlo", "consolas", "cmtt", "inconsolata", "sourcecode", "monaco", "firacode"].contains { low.contains($0) }

        usual = 500
        if isWide {
            usual = number(details, "DW") ?? 1000
            if CGPDFDictionaryGetArray(details, "W", &array), let array { readWide(array) }
        } else if CGPDFDictionaryGetArray(details, "Widths", &array), let array {
            let first = Int(number(details, "FirstChar") ?? 0)
            for index in 0..<CGPDFArrayGetCount(array) {
                var value: CGFloat = 0
                if CGPDFArrayGetNumber(array, index, &value) { widths[first + index] = value }
            }
        }
    }

    /// Entries are "first [w w w]" or "first last w".
    private func readWide(_ array: CGPDFArrayRef) {
        var index = 0
        let count = CGPDFArrayGetCount(array)
        while index + 1 < count {
            var first: CGFloat = 0, inner: CGPDFArrayRef?
            guard CGPDFArrayGetNumber(array, index, &first) else { return }
            if CGPDFArrayGetArray(array, index + 1, &inner), let inner {
                for offset in 0..<CGPDFArrayGetCount(inner) {
                    var value: CGFloat = 0
                    if CGPDFArrayGetNumber(inner, offset, &value) { widths[Int(first) + offset] = value }
                }
                index += 2
            } else {
                var last: CGFloat = 0, value: CGFloat = 0
                guard index + 2 < count, CGPDFArrayGetNumber(array, index + 1, &last), CGPDFArrayGetNumber(array, index + 2, &value),
                      last >= first, last - first < 70000 else { return }
                for code in Int(first)...Int(last) { widths[code] = value }
                index += 3
            }
        }
    }

    /// How far the letters move the pen, for a font of size 1.
    func advance(_ string: CGPDFStringRef, letterSpace: CGFloat, wordSpace: CGFloat) -> CGFloat {
        guard let bytes = CGPDFStringGetBytePtr(string) else { return 0 }
        let count = CGPDFStringGetLength(string)
        var result: CGFloat = 0
        for index in stride(from: 0, to: count - (isWide ? 1 : 0), by: isWide ? 2 : 1) {
            let code = isWide ? Int(bytes[index]) << 8 | Int(bytes[index + 1]) : Int(bytes[index])
            result += (widths[code] ?? usual) / 1000 + letterSpace + (!isWide && code == 32 ? wordSpace : 0)
        }
        return result
    }

    /// The name that Word lists the font under, as well as it can be guessed.
    static func family(_ name: String) -> String {
        if let known = NSFont(name: name, size: 12)?.familyName, !known.hasPrefix(".") { return known }
        let low = name.lowercased()
        if low.hasPrefix("cm") || low.hasPrefix("lm") || low.hasPrefix("sfrm") || low.hasPrefix("nimbusrom") || low.hasPrefix("times") { return "Times New Roman" }
        if low.hasPrefix("arial") || low.hasPrefix("nimbussan") || low.hasPrefix("helvetica") || name.isEmpty { return "Arial" }
        let base = name.prefix { $0 != "-" && $0 != "," }.replacingOccurrences(of: "(PS)?MT$", with: "", options: .regularExpression)
        return base.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
    }
}
