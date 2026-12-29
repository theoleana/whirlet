import AppKit

/// The private details that were found, to tick what should be covered. Clicking one shows it on its page.
final class SuggestionList: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var items: [PrivateSearch.Item] = []
    private(set) var ticked = Set<Int>()
    /// The row that was clicked.
    var onShow: (PrivateSearch.Item) -> Void = { _ in }
    var onCover: ([PrivateSearch.Item]) -> Void = { _ in }
    let table = NSTableView()
    let all = NSButton(checkboxWithTitle: "All", target: nil, action: nil)
    let cover = LookButton("Cover Ticked")
    let skip = LookButton("Cover None")
    private let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        let back = Panel(Look.pill, radius: 14, isOutlined: true), scroll = NSScrollView()
        for (id, width) in [("text", 300.0), ("kind", 170), ("pages", 130)] {
            let column = NSTableColumn(identifier: .init(id))
            column.width = width
            column.minWidth = 80
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.rowHeight = 24
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Suggestions")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        for (button, action) in [(all, #selector(allChosen)), (cover, #selector(coverChosen)), (skip, #selector(skipChosen))] as [(NSButton, Selector)] {
            button.target = self
            button.action = action
        }
        all.allowsMixedState = true
        count.textColor = .secondaryLabelColor
        let row = NSStackView(views: [all, count, MarkWindow.space(), skip, cover]), stack = NSStackView(views: [scroll, row])
        row.spacing = 10
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for view in [back, stack] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            let inset: CGFloat = view === stack ? 10 : 0
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset), view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
                                         view.topAnchor.constraint(equalTo: topAnchor, constant: inset), view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset)])
        }
        for view in [scroll, row] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        heightAnchor.constraint(equalToConstant: 184).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func open(_ items: [PrivateSearch.Item]) {
        self.items = items
        ticked = Set(items.indices)
        table.reloadData()
        refresh()
    }

    private func refresh() {
        all.state = ticked.isEmpty ? .off : ticked.count == items.count ? .on : .mixed
        count.stringValue = "\(ticked.count) of \(items.count) ticked"
        cover.isEnabled = !ticked.isEmpty
    }

    func tick(_ row: Int, _ isTicked: Bool) {
        if isTicked { ticked.insert(row) } else { ticked.remove(row) }
        refresh()
    }

    @objc private func allChosen() {
        ticked = ticked.count == items.count ? [] : Set(items.indices)
        table.reloadData()
        refresh()
    }

    @objc private func ticked(_ sender: NSButton) {
        table.selectRowIndexes([sender.tag], byExtendingSelection: false)
        tick(sender.tag, sender.state == .on)
    }

    @objc private func coverChosen() { onCover(ticked.sorted().map { items[$0] }) }
    @objc private func skipChosen() { onCover([]) }

    static func pages(_ item: PrivateSearch.Item) -> String {
        let pages = item.pages.map { String($0 + 1) }
        return pages.count == 1 ? "Page \(pages[0])" : "Pages \(pages.prefix(4).joined(separator: ", "))\(pages.count > 4 ? "…" : "")"
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let view: NSView
        if column?.identifier.rawValue == "text" {
            let box = NSButton(checkboxWithTitle: item.text, target: self, action: #selector(ticked(_:)))
            box.tag = row
            box.state = ticked.contains(row) ? .on : .off
            box.lineBreakMode = .byTruncatingTail
            box.toolTip = item.text
            box.setAccessibilityLabel("\(item.kind.words): \(item.text), \(Self.pages(item))")
            view = box
        } else {
            let label = NSTextField(labelWithString: column?.identifier.rawValue == "kind" ? item.kind.words : Self.pages(item))
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            view = label
        }
        let cell = NSTableCellView()
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), view.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                                     view.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { if items.indices.contains(table.selectedRow) { onShow(items[table.selectedRow]) } }
}
