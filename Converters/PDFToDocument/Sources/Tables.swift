import CoreGraphics

/// A table drawn with lines.
struct Grid {
    let box: CGRect
    /// Left to right, and top to bottom.
    let xs: [CGFloat], ys: [CGFloat]

    var rows: Int { ys.count - 1 }
    var columns: Int { xs.count - 1 }

    /// Row and column of a point.
    func cell(_ point: CGPoint) -> (Int, Int)? {
        guard box.insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        let column = xs.dropFirst().firstIndex { point.x <= $0 } ?? columns
        let row = ys.dropFirst().firstIndex { point.y >= $0 } ?? rows
        return (row - 1, column - 1)
    }

    /// Lines that touch each other form one table.
    static func find(horizontal: [CGRect], vertical: [CGRect]) -> [Grid] {
        let lines = horizontal.map { ($0, true) } + vertical.map { ($0, false) }
        guard !vertical.isEmpty, horizontal.count > 1, lines.count < 6000 else { return [] }
        var parent = Array(lines.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        let near = lines.map { $0.0.insetBy(dx: -1.5, dy: -1.5) }
        for i in lines.indices {
            for j in lines.indices where j > i && near[i].intersects(near[j]) { parent[root(i)] = root(j) }
        }
        return Dictionary(grouping: lines.indices, by: root).values.compactMap { group in
            let xs = distinct(group.filter { !lines[$0].1 }.map { lines[$0].0.midX })
            let ys = Array(distinct(group.filter { lines[$0].1 }.map { lines[$0].0.midY }).reversed())
            guard xs.count >= 2, ys.count >= 2, (xs.count - 1) * (ys.count - 1) >= 2, xs.count <= 40 else { return nil }
            let box = CGRect(x: xs[0], y: ys.last!, width: xs.last! - xs[0], height: ys[0] - ys.last!)
            return Grid(box: box, xs: xs, ys: ys)
        }.sorted { $0.box.maxY > $1.box.maxY }
    }

    private static func distinct(_ values: [CGFloat]) -> [CGFloat] {
        values.sorted().reduce(into: []) { result, value in if result.last.map({ value - $0 > 4 }) ?? true { result.append(value) } }
    }
}
