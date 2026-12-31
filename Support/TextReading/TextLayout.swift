import CoreGraphics

/// Puts the lines that were found in a picture together as they stand there.
public enum TextLayout {
    /// To be joined without anything between them. Keeps the lines, joins what stands side by side, and leaves an empty line at larger
    /// gaps. The boxes are in fractions of the picture, from the bottom left. Empty if there are no lines.
    public static func pieces(_ lines: [(text: String, box: CGRect)]) -> [String] {
        var text: [String] = [], last: CGRect?
        for line in lines {
            if let last {
                let overlap = min(last.maxY, line.box.maxY) - max(last.minY, line.box.minY)
                if overlap > min(last.height, line.box.height) * 0.6, line.box.minX >= last.maxX {
                    text.append("  ")
                } else {
                    let gap = last.minY - line.box.maxY
                    text.append(gap > max(last.height, line.box.height) * 0.9 || gap < -last.height * 2 ? "\n\n" : "\n")
                }
            }
            text.append(line.text)
            last = line.box
        }
        return text.isEmpty ? [] : text + ["\n"]
    }

    public static func pieces(_ lines: [TextLine]) -> [String] { pieces(lines.map { ($0.text, $0.corners.box) }) }
}
