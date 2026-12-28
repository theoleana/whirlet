import AppKit
import ConverterCore

/// Shows the pages of a PDF, to cover parts of them with black boxes: drawn by hand, or over every match of some words.
final class AreasWindow: MarkWindow {
    let search = NSSearchField()
    let found = MarkWindow.words("Check every page yourself: search can miss words, and it can't read pictures.")
    private var searched = ""
    private(set) var isSearching = false

    init(_ request: InputRequest, _ question: AreaQuestion, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        super.init(request, file: question.file, finish: finish)
        window.initialFirstResponder = canvas
    }

    override var rowsAbove: [NSView] {
        search.placeholderString = "Words to cover everywhere"
        search.sendsWholeSearchString = true
        search.sendsSearchStringImmediately = false
        search.target = self
        search.action = #selector(searchChosen)
        search.setAccessibilityLabel("Words to cover everywhere")
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        let cover = NSButton(title: "Cover All", target: self, action: #selector(searchChosen))
        cover.toolTip = "Put a box over every match"
        let tools = NSStackView(views: [group([.add, .remove]), search, cover, Self.space(), group([.undo, .redo]), group([.smaller, .larger])])
        tools.spacing = 12
        return [Self.words("Drag over what should go. Click a box to move, resize or remove it."), tools]
    }

    override var rowsBelow: [NSView] { [found] }

    override var answer: InputAnswer? { canvas.list.marks.isEmpty || isSearching ? nil : .areas(canvas.list.areas) }

    override var summary: String {
        let boxes = canvas.list.marks.count, pages = Set(canvas.list.marks.map(\.area.index)).count
        return boxes == 0 ? "Nothing covered yet" : "\(boxes == 1 ? "1 box" : "\(boxes) boxes") on \(pages == 1 ? "1 page" : "\(pages) pages")"
    }

    override func focusSearch() { window.makeFirstResponder(search) }

    /// Return right after typing means "search", not "I'm done".
    override func handlesReturn() -> Bool {
        guard search.currentEditor() != nil, !search.stringValue.isEmpty, search.stringValue != searched else { return false }
        searchChosen()
        return true
    }

    @objc func searchChosen() {
        let words = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isUsable, !isSearching, !words.isEmpty else { return }
        searched = search.stringValue
        isSearching = true
        found.stringValue = "Searching…"
        refresh()
        pictures.read({ PageSearch.run(words, in: $0, isStopped: $1) }) { [weak self] result in
            guard let self else { return }
            self.isSearching = false
            self.canvas.add(result.areas)
            self.found.stringValue = Self.explain(result, words)
            self.say(self.found.stringValue)
            self.refresh()
        }
    }

    static func explain(_ result: PageSearch.Result, _ words: String) -> String {
        if result.unreadable == result.pageCount { return "This PDF has no readable text, as in a scan, so search can't work. Draw the boxes by hand." }
        var text = result.matches == 0 ? "“\(words)” wasn't found." : "Covered \(result.matches == 1 ? "1 match" : "\(result.matches) matches") of “\(words)”."
        if result.unreadable > 0 { text += " \(result.unreadable == 1 ? "1 page has" : "\(result.unreadable) pages have") no readable text and couldn't be searched." }
        return text + " Check every page yourself: search can miss words, and it can't read pictures."
    }
}
