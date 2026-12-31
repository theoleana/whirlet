import AppKit
import ConverterCore

/// Asks for new names and shows every one of them before anything happens. Escape, Cancel and the close button all cancel.
final class RenameWindow: NSObject, NSTextFieldDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let panel: NSPanel
    let name = NSTextField()
    /// The first number, only with several files.
    let start = NSTextField()
    let order = NSPopUpButton()
    let table = NSTableView()
    let problem = NSTextField(labelWithString: "")
    let action = LookButton("Rename", .main)
    private(set) var rows: [RenameBatch.Row] = []
    private let batch: RenameBatch
    private var previousApp: NSRunningApplication?
    private var finish: ((RenameWindow, [RenameBatch.Row]?) -> Void)?
    private static let width: CGFloat = 520, rowHeight: CGFloat = 24, mostRows = 8

    /// `finish` is called once, with nil if the person cancelled.
    init(_ batch: RenameBatch, finish: @escaping (RenameWindow, [RenameBatch.Row]?) -> Void) {
        (self.batch, self.finish) = (batch, finish)
        panel = InputPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        let inside = Self.width - 40
        name.stringValue = batch.suggested
        name.placeholderString = batch.count == 1 ? "New name" : "Name, such as Lecture"
        name.setAccessibilityLabel(batch.count == 1 ? "New name" : "Name for all of them")
        for field in [name, start] {
            field.delegate = self
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
        }
        var views: [NSView] = [Look.title(batch.count == 1 ? "Rename" : "Rename \(batch.count) items"), name]
        name.widthAnchor.constraint(equalToConstant: inside).isActive = true
        if batch.count > 1 {
            start.stringValue = "1"
            start.alignment = .right
            start.setAccessibilityLabel("First number")
            start.widthAnchor.constraint(equalToConstant: 64).isActive = true
            order.addItems(withTitles: RenameBatch.Order.allCases.map(\.title))
            order.target = self
            order.action = #selector(orderChosen)
            order.setAccessibilityLabel("Order of the numbers")
            let row = NSStackView(views: [NSTextField(labelWithString: "First number:"), start, NSTextField(labelWithString: "Order:"), order])
            row.setCustomSpacing(18, after: start)
            views.append(row)
        }
        views.append(list(width: inside))
        problem.font = .systemFont(ofSize: 11)
        problem.lineBreakMode = .byWordWrapping
        problem.maximumNumberOfLines = 2
        problem.widthAnchor.constraint(equalToConstant: inside).isActive = true
        problem.heightAnchor.constraint(equalToConstant: 28).isActive = true
        views.append(problem)

        let cancel = LookButton("Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        action.target = self
        action.action = #selector(accepted)
        action.keyEquivalent = "\r"
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [space, cancel, action])
        buttons.widthAnchor.constraint(equalToConstant: inside).isActive = true
        views.append(buttons)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 38, left: 20, bottom: 18, right: 20)
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let size = stack.fittingSize
        Look.dress(panel, stack)
        panel.setContentSize(size)
        panel.title = Build.name
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.initialFirstResponder = name
        check()
    }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        panel.setFrameOrigin(WheelGeometry.frame(size: panel.frame.size, near: point, inside: screen?.visibleFrame ?? .zero).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)  // Typing must go here, not to Finder.
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(name)
    }

    /// The old and new names on a sheet of glass, scrolling if there are many.
    private func list(width: CGFloat) -> NSView {
        for (id, share) in [("old", 0.5), ("new", 0.5)] {
            let column = NSTableColumn(identifier: .init(id))
            column.width = (width - 20) * share
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.refusesFirstResponder = true
        table.setAccessibilityLabel("Old and new names")
        (table.dataSource, table.delegate) = (self, self)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = batch.count > Self.mostRows
        scroll.verticalScrollElasticity = batch.count > Self.mostRows ? .automatic : .none
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let card = Panel(Look.card, radius: 12, isOutlined: true)
        card.addSubview(scroll)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: width),
            card.heightAnchor.constraint(equalToConstant: CGFloat(min(max(batch.count, 1), Self.mostRows)) * Self.rowHeight + 12),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8), scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: 6), scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
        ])
        return card
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let column else { return nil }
        let isNew = column.identifier.rawValue == "new", item = rows[row]
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView ?? Self.cell(column.identifier)
        cell.textField?.stringValue = isNew ? "→  \(item.newTitle)" : item.oldTitle
        cell.textField?.textColor = !isNew ? .secondaryLabelColor : item.problem != nil ? .systemRed : .labelColor
        cell.textField?.setAccessibilityLabel(isNew ? "becomes \(item.newTitle)" + (item.problem.map { ", \($0)" } ?? "") : item.oldTitle)
        cell.toolTip = isNew ? item.problem ?? item.newTitle : item.oldTitle
        return cell
    }

    private static func cell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView(), words = NSTextField(labelWithString: "")
        cell.identifier = id
        words.lineBreakMode = .byTruncatingMiddle  // The number and the ending are at the end.
        words.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(words)
        cell.textField = words
        NSLayoutConstraint.activate([words.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), words.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                                     words.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }

    func controlTextDidChange(_ notification: Notification) { check() }
    @objc private func orderChosen() { check() }

    private func check() {
        let typed = name.stringValue, number = batch.count == 1 ? 1 : Int(start.stringValue.trimmingCharacters(in: .whitespaces)).flatMap { (0...999_999).contains($0) ? $0 : nil }
        let isEmpty = batch.isEmpty(typed)
        let shown = batch.rows(typed, start: number ?? 1, order: chosenOrder)
        if shown != rows {
            rows = shown
            table.reloadData()
        }
        let refused = rows.indices.filter { rows[$0].problem != nil }
        var words = batch.problem(typed) ?? (number == nil ? "The first number can be 0 to 999999." : nil)
        if words == nil, let first = refused.first, let why = rows[first].problem {
            // Which file: the one that is in the way for a taken name, and otherwise the one that can't be renamed.
            words = "\(why == RenameBatch.nameTaken ? rows[first].newTitle : rows[first].oldTitle): \(why)\(refused.count > 1 ? ", and \(refused.count - 1) more like this" : "")."
            table.scrollRowToVisible(first)
        }
        problem.textColor = words == nil ? .secondaryLabelColor : .systemRed
        problem.stringValue = words ?? "The endings stay as they are. Undo in the menu bar icon gives the old names back."
        action.isEnabled = words == nil && !isEmpty && rows.contains(where: \.changes)
    }

    private var chosenOrder: RenameBatch.Order { RenameBatch.Order(rawValue: order.indexOfSelectedItem) ?? .name }

    @objc private func accepted() { if action.isEnabled { end(rows) } }
    @objc private func cancelled() { end(nil) }
    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: [RenameBatch.Row]?) {
        guard let finish else { return }
        self.finish = nil
        panel.orderOut(nil)
        if NSApp.isActive { previousApp?.activate() }  // Back to where the drag came from.
        finish(self, answer)
    }
}
