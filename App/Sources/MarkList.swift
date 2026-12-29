import ConverterCore
import CoreGraphics

/// The boxes on the pages, without any window: what is selected, and Undo.
struct MarkList {
    struct Mark: Equatable {
        let id: Int
        var area: PageArea
        /// For words typed on the page.
        var text: String?
    }

    private(set) var marks: [Mark] = []
    private(set) var selected: Int?
    private var done: [[Mark]] = [], undone: [[Mark]] = []
    private var nextID = 0

    var areas: [PageArea] { marks.map(\.area) }
    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var selectedMark: Mark? { marks.first { $0.id == selected } }

    mutating func select(_ id: Int?) { selected = marks.contains { $0.id == id } ? id : nil }

    /// The next or previous one in the order of the pages. False at the end.
    mutating func selectNext(_ steps: Int) -> Bool {
        let order = marks.sorted { ($0.area.index, $0.area.rect.minY, $0.area.rect.minX, $0.id) < ($1.area.index, $1.area.rect.minY, $1.area.rect.minX, $1.id) }
        let now = order.firstIndex { $0.id == selected }
        let next = now.map { $0 + steps } ?? (steps > 0 ? 0 : order.count - 1)
        guard order.indices.contains(next) else { return false }
        selected = order[next].id
        return true
    }

    private mutating func change(_ new: [Mark]) {
        guard new != marks else { return }
        done.append(marks)
        if done.count > 200 { done.removeFirst() }
        undone = []
        marks = new
        select(selected)
    }

    /// Adds the ones that aren't there yet, as one step. Returns how many were new.
    @discardableResult mutating func add(_ areas: [PageArea]) -> Int {
        var new = marks
        for area in areas where !new.contains(where: { $0.area == area }) {
            new.append(Mark(id: nextID, area: area))
            nextID += 1
        }
        let count = new.count - marks.count
        change(new)
        if areas.count == 1 { selected = marks.last { $0.area == areas[0] }?.id }
        return count
    }

    mutating func add(_ area: PageArea, text: String) {
        change(marks + [Mark(id: nextID, area: area, text: text)])
        selected = nextID
        nextID += 1
    }

    mutating func replace(_ id: Int, with area: PageArea, text: String? = nil) { change(marks.map { $0.id == id ? Mark(id: id, area: area, text: text ?? $0.text) : $0 }) }

    mutating func removeSelected() { change(marks.filter { $0.id != selected }) }

    /// Changes every box, without a way back: the old ones wouldn't fit any more.
    mutating func reshape(_ change: (PageArea) -> PageArea) {
        marks = marks.map { Mark(id: $0.id, area: change($0.area), text: $0.text) }
        (done, undone) = ([], [])
    }

    mutating func undo() {
        guard let last = done.popLast() else { return }
        undone.append(marks)
        marks = last
        select(selected)
    }

    mutating func redo() {
        guard let next = undone.popLast() else { return }
        done.append(marks)
        marks = next
        select(selected)
    }
}
