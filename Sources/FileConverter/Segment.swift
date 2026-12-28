import ConverterCore

/// One slice of the wheel.
struct Segment {
    let operation: Operation
    let title: String
    let symbol: String  // SF Symbols name

    init(_ operation: Operation) {
        self.operation = operation
        switch operation {
        case .toPDF: (title, symbol) = ("PDF", "doc.richtext")
        case .compress: (title, symbol) = ("Compress", "arrow.down.right.and.arrow.up.left")
        case .split: (title, symbol) = ("Split", "scissors")
        case .toJPG: (title, symbol) = ("JPG", "photo")
        case .toPNG: (title, symbol) = ("PNG", "photo")
        case .toText: (title, symbol) = ("Text", "text.alignleft")
        case .merge: (title, symbol) = ("Merge", "square.stack.3d.up")
        }
    }
}
