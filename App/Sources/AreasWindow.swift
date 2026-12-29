import AppKit
import ConverterCore
import PDFKit

/// Shows the pages of a PDF, to cover parts of them with black boxes: drawn by hand, or over every match of some words.
final class AreasWindow: MarkWindow {
    let search = NSSearchField()
    let found = MarkWindow.words("Check every page yourself: search can miss words, and it can't read pictures.")
    private var searched = ""
    private(set) var isSearching = false
    let suggest = LookButton("Suggest Private Details")
    let suggestions = SuggestionList()
    /// Set while it goes through the pages for private details.
    private var suggesting: Flag?

    init(_ request: InputRequest, _ question: AreaQuestion, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        super.init(request, file: question.file, finish: finish)
        window.initialFirstResponder = canvas
        suggestions.isHidden = true
        suggestions.onShow = { [weak self] item in
            self?.canvas.strong = item.areas
            item.areas.first.map { self?.canvas.show($0) }
        }
        suggestions.onCover = { [weak self] in self?.cover($0) }
    }

    deinit { suggesting?.set() }

    override var rowsAbove: [NSView] {
        search.placeholderString = "Words to cover everywhere"
        search.sendsWholeSearchString = true
        search.sendsSearchStringImmediately = false
        search.target = self
        search.action = #selector(searchChosen)
        search.setAccessibilityLabel("Words to cover everywhere")
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        let cover = LookButton("Cover All", target: self, action: #selector(searchChosen))
        cover.toolTip = "Put a box over every match"
        let tools = NSStackView(views: [group([.add, .remove]), search, cover, Self.space(), group([.undo, .redo]), group([.smaller, .larger])])
        tools.spacing = 12
        suggest.target = self
        suggest.action = #selector(suggestChosen)
        suggest.toolTip = "Look for names, email addresses, phone numbers, addresses and bank details. Nothing leaves this Mac."
        let words = Self.words("Drag over what should go. Click a box to move, resize or remove it.")
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let top = NSStackView(views: [words, Self.space(), suggest])
        return [top, tools]
    }

    override var rowsBelow: [NSView] { [suggestions, found] }

    override var answer: InputAnswer? { canvas.list.marks.isEmpty || isSearching || !suggestions.isHidden ? nil : .areas(canvas.list.areas) }

    override var summary: String {
        if !suggestions.isHidden { return "Check the suggestions first" }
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
        guard isUsable, !isSearching, suggestions.isHidden, !words.isEmpty else { return }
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

    // MARK: Private details

    /// The same button stops it, because reading scans takes a while.
    @objc func suggestChosen() {
        if let suggesting { return suggesting.set() }
        guard isUsable, !isSearching, suggestions.isHidden else { return }
        let stop = Flag(), file = file
        suggesting = stop
        isSearching = true
        suggest.title = "Stop"
        found.stringValue = "Looking for private details…"
        refresh()
        // Not where the pages are drawn, so that they can be read meanwhile.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var last = Date.distantPast
            let result = PDFDocument(url: file).map { document in
                PrivateSearch.run(in: document, isStopped: { stop.isSet }) { page in
                    guard Date().timeIntervalSince(last) > 0.3 else { return }
                    last = Date()
                    let count = document.pageCount
                    DispatchQueue.main.async { if self?.suggesting === stop { self?.found.stringValue = "Looking for private details on page \(page) of \(count)…" } }
                }
            }
            DispatchQueue.main.async { self?.suggested(result) }
        }
    }

    private func suggested(_ result: PrivateSearch.Result?) {
        (suggesting, isSearching) = (nil, false)
        suggest.title = "Suggest Private Details"
        if let result {
            found.stringValue = Self.explain(result)
            canvas.suggestions = result.items.flatMap(\.areas)
            suggestions.open(result.items)
            suggestions.isHidden = result.items.isEmpty
        } else { found.stringValue = "This PDF can't be opened any more." }
        say(found.stringValue)
        refresh()
    }

    private func cover(_ items: [PrivateSearch.Item]) {
        suggestions.isHidden = true
        (canvas.suggestions, canvas.strong) = ([], [])
        let areas = items.flatMap(\.areas)
        if !areas.isEmpty { canvas.add(areas) }
        found.stringValue = (items.isEmpty ? "Nothing was covered. " : "") + Self.caution
        say(found.stringValue)
        window.makeFirstResponder(canvas)
        refresh()
    }

    static let caution = "Suggestions can miss private details. Check every page yourself before you save."

    static func explain(_ result: PrivateSearch.Result) -> String {
        func pages(_ count: Int) -> String { count == 1 ? "1 page" : "\(count) pages" }
        var parts: [String] = []
        if result.unreadable == result.searched, result.searched > 0 { parts.append("No text could be read in this PDF, so nothing was searched.") } else {
            if result.items.isEmpty { parts.append("No suggestions, but there may still be private details.") } else { parts.append("Untick what should stay readable.") }
            if result.unreadable > 0 { parts.append("\(pages(result.unreadable)) had no text that could be read and \(result.unreadable == 1 ? "wasn't" : "weren't") searched.") }
        }
        if result.recognised > 0 { parts.append("\(pages(result.recognised)) \(result.recognised == 1 ? "is a picture, so its" : "are pictures, so their") text was recognised, with possible mistakes.") }
        if result.searched < result.pageCount { parts.append("Stopped: \(pages(result.pageCount - result.searched)) \(result.pageCount - result.searched == 1 ? "wasn't" : "weren't") searched.") }
        return (parts + [caution]).joined(separator: " ")
    }

    override func refresh() {
        super.refresh()
        suggest.isEnabled = isUsable && suggestions.isHidden && (!isSearching || suggesting != nil)
    }

    static func explain(_ result: PageSearch.Result, _ words: String) -> String {
        if result.unreadable == result.pageCount { return "This PDF has no readable text, as in a scan, so search can't work. Draw the boxes by hand." }
        var text = result.matches == 0 ? "“\(words)” wasn't found." : "Covered \(result.matches == 1 ? "1 match" : "\(result.matches) matches") of “\(words)”."
        if result.unreadable > 0 { text += " \(result.unreadable == 1 ? "1 page has" : "\(result.unreadable) pages have") no readable text and couldn't be searched." }
        return text + " Check every page yourself: search can miss words, and it can't read pictures."
    }
}
