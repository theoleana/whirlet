import ConverterCore

/// The pages being arranged, without any window. A page is known by its place in the original, because it is never there twice.
struct PageList {
    private struct State: Equatable {
        var pages: [PageChoice]
        var selection: Set<Int>
    }

    private var state: State
    private var undone: [State] = []
    private var done: [State] = []
    let original: [PageChoice]

    init(count: Int) {
        original = (0..<count).map { PageChoice(index: $0) }
        state = State(pages: original, selection: [])
    }

    var pages: [PageChoice] { state.pages }
    /// By place in the original.
    var selection: Set<Int> { state.selection }
    /// Where the selected pages are now.
    var places: [Int] { pages.indices.filter { selection.contains(pages[$0].index) } }
    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var isChanged: Bool { pages != original }
    var canFinish: Bool { !pages.isEmpty && isChanged }

    /// Selecting isn't a step of its own for Undo.
    mutating func select(places: Set<Int>) {
        state.selection = Set(places.filter(pages.indices.contains).map { pages[$0].index })
    }

    private mutating func change(_ edit: (inout State) -> Void) {
        var new = state
        edit(&new)
        guard new.pages != state.pages else { return }
        done.append(state)
        if done.count > 500 { done.removeFirst() }
        undone = []
        state = new
    }

    mutating func turn(by degrees: Int) {
        change { state in
            state.pages = state.pages.map {
                state.selection.contains($0.index) ? PageChoice(index: $0.index, turn: (($0.turn + degrees) % 360 + 360) % 360) : $0
            }
        }
    }

    /// The page that takes the place of the deleted ones is selected, so the keyboard can carry on.
    mutating func delete() {
        guard let first = places.first else { return }
        change { state in
            state.pages.removeAll { state.selection.contains($0.index) }
            state.selection = state.pages.isEmpty ? [] : [state.pages[min(first, state.pages.count - 1)].index]
        }
    }

    mutating func keepOnlySelected() {
        guard !selection.isEmpty else { return }
        change { state in state.pages.removeAll { !state.selection.contains($0.index) } }
    }

    /// Puts the pages at `places` together, in their present order, before the page that is now at `target` (or at the end).
    mutating func move(places: [Int], to target: Int) {
        let moving = Set(places.filter(pages.indices.contains))
        guard !moving.isEmpty, (0...pages.count).contains(target) else { return }
        change { state in
            let old = state.pages
            let block = moving.sorted().map { old[$0] }
            state.pages = old.indices.filter { $0 < target && !moving.contains($0) }.map { old[$0] } + block
                + old.indices.filter { $0 >= target && !moving.contains($0) }.map { old[$0] }
            state.selection = Set(block.map(\.index))
        }
    }

    /// Moves the selected pages by so many places, stopping at the ends.
    mutating func moveSelection(by steps: Int) {
        guard let first = places.first, let last = places.last else { return }
        move(places: places, to: steps < 0 ? max(first + steps, 0) : min(last + 1 + steps, pages.count))
    }

    mutating func undo() {
        guard let last = done.popLast() else { return }
        undone.append(state)
        state = last
    }

    mutating func redo() {
        guard let next = undone.popLast() else { return }
        done.append(state)
        state = next
    }
}
