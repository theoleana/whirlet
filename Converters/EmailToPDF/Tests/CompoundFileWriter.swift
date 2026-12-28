import Foundation

/// Writes a small compound file, to test the reader with. Everything goes in full blocks except streams under 4096 bytes.
struct CompoundFileWriter {
    indirect enum Item { case stream(Data), folder([String: Item]) }

    static func data(_ items: [String: Item]) -> Data {
        struct Entry { var name: String, kind: UInt8, left = -1, right = -1, child = -1, start = -2, size = 0 }
        var entries = [Entry(name: "Root Entry", kind: 5)], small = Data(), smallTable: [Int] = [], blocks: [Data] = [], table: [Int] = []

        func addBlocks(_ data: Data) -> Int {
            guard !data.isEmpty else { return -2 }
            let first = blocks.count, count = (data.count + 511) / 512
            for index in 0..<count {
                let part = data.dropFirst(index * 512).prefix(512)
                blocks.append(part + Data(count: 512 - part.count))
                table.append(index == count - 1 ? -2 : first + index + 1)
            }
            return first
        }
        func add(_ items: [String: Item]) -> Int {
            var first = -1, previous = -1
            for (name, item) in items.sorted(by: { $0.key < $1.key }) {
                let index = entries.count
                entries.append(Entry(name: name, kind: 2))
                // A list instead of a balanced tree is allowed.
                if previous < 0 { first = index } else { entries[previous].right = index }
                previous = index
                switch item {
                case .folder(let inner):
                    entries[index].kind = 1
                    entries[index].child = add(inner)
                case .stream(let data):
                    entries[index].size = data.count
                    if data.count >= 4096 { entries[index].start = addBlocks(data) } else if !data.isEmpty {
                        let count = (data.count + 63) / 64, start = smallTable.count
                        entries[index].start = start
                        small += data + Data(count: count * 64 - data.count)
                        smallTable += (0..<count).map { $0 == count - 1 ? -2 : start + $0 + 1 }
                    }
                }
            }
            return first
        }
        func number(_ value: Int, _ size: Int = 4) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }

        entries[0].child = add(items)
        entries[0].size = small.count
        entries[0].start = addBlocks(small)
        var smallNumbers = Data(smallTable.flatMap { number($0) })
        while smallNumbers.count % 512 != 0 { smallNumbers += number(-1) }
        let smallStart = addBlocks(smallNumbers)
        var directory = Data()
        while entries.count % 4 != 0 { entries.append(Entry(name: "", kind: 0)) }
        for entry in entries {
            let name = entry.name.data(using: .utf16LittleEndian)!
            directory += name + Data(count: 64 - name.count) + number(entry.name.isEmpty ? 0 : name.count + 2, 2) + Data([entry.kind, 1])
            directory += number(entry.left) + number(entry.right) + number(entry.child) + Data(count: 36) + number(entry.start) + number(entry.size, 8)
        }
        let directoryStart = addBlocks(directory)
        var tableBlocks = 1
        while tableBlocks * 128 < table.count + tableBlocks { tableBlocks += 1 }
        let tableStart = blocks.count
        table += Array(repeating: -3, count: tableBlocks)
        while table.count % 128 != 0 { table.append(-1) }

        var header = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 16) + number(0x3E, 2) + number(3, 2) + number(0xFFFE, 2) + number(9, 2) + number(6, 2)
        header += Data(count: 10) + number(tableBlocks) + number(directoryStart) + number(0) + number(4096) + number(smallStart)
        header += number(smallNumbers.count / 512) + number(-2) + number(0)
        header += Data((0..<109).flatMap { number($0 < tableBlocks ? tableStart + $0 : -1) })
        return header + blocks.reduce(Data(), +) + Data(table.flatMap { number($0) })
    }
}
