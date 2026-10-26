import AppKit
import SwiftUI

enum Syntax {
    static func highlightColour(_ highlight: TextHighlight, rules: [HighlightRule]) -> NSColor {
        guard rules.indices.contains(highlight.rule) else { return Palette.highlights[0] }
        return Palette.highlights[rules[highlight.rule].colour % Palette.highlights.count]
    }
    static let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let patterns: [(NSRegularExpression, NSColor)] = [
        (#"\"(?:[^\"\\]|\\.)*\"|'[^']*'"#, Palette.native(light: 0x3B672E, dark: 0xB0CCA9)),
        (#"\b(?:true|false|null|nil)\b"#, Palette.native(light: 0x704B9A, dark: 0xD0B6E2)),
        (#"\b\d+(?:\.\d+)?\b"#, Palette.native(light: 0x3B5E87, dark: 0xBCCEE3)),
        (#"\b(?:[A-Za-z_][A-Za-z0-9_]*)(?=\s*[=:])"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"\"(?:[^\"\\]|\\.)*\"(?=\s*:)"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"(?<=<)[\p{L}_:][\p{L}\p{N}_.:-]*|(?<=</)[\p{L}_:][\p{L}\p{N}_.:-]*"#, Palette.native(light: 0x704B9A, dark: 0xD0B6E2)),
        (#"[\p{L}_:][\p{L}\p{N}_.:-]*(?=\s*=)"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"&(?:#[0-9]+|#x[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#, Palette.native(light: 0x805600, dark: 0xE7CC8B)),
        (#"<!--[\s\S]*?(?:-->|$)|<!\[CDATA\[|\]\]>|<\?[\s\S]*?(?:\?>|$)"#, Palette.mutedNS)
    ].compactMap { pattern, colour in (try? NSRegularExpression(pattern: pattern)).map { ($0, colour) } }

    static func attributed(_ text: String, highlights: [TextHighlight] = [], rules: [HighlightRule] = [], fontSize: CGFloat = 13) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), .foregroundColor: Palette.textNS
        ])
        let range = NSRange(location: 0, length: result.length)
        for (regex, colour) in patterns {
            regex.enumerateMatches(in: text, range: range) { match, _, _ in
                if let match { result.addAttribute(.foregroundColor, value: colour, range: match.range) }
            }
        }
        for highlight in highlights where rules.indices.contains(highlight.rule) && highlight.start + highlight.length <= result.length {
            let colour = highlightColour(highlight, rules: rules)
            let range = NSRange(location: highlight.start, length: highlight.length)
            result.addAttributes([.backgroundColor: colour.withAlphaComponent(0.23), .foregroundColor: colour], range: range)
        }
        return result
    }
}

private final class ActionButton: NSButton {
    var actionHandler: (() -> Void)?
    init(symbol: String, help: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        imageScaling = .scaleProportionallyDown
        isBordered = false
        contentTintColor = Palette.mutedNS
        toolTip = help
        target = self
        self.action = #selector(invoke)
        actionHandler = action
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { actionHandler?() }
}

private final class LogCell: NSTableCellView {
    var row: LogRow?
    var rules: [HighlightRule] = []
    var expanded = false
    var bookmarked = false
    var fontSize: CGFloat = 13
    var wrap = true
    var expandedPreview = ""
    var previewHighlights: [TextHighlight] = []
    var baseHeight: CGFloat { wrap ? max(60, fontSize * 3.2 + 12) : max(38, fontSize * 2 + 14) }
    var disclosure: ActionButton?
    var bookmark: ActionButton?
    var matchBadge: ActionButton?
    override var isFlipped: Bool { true }

    func configure(row: LogRow, rules: [HighlightRule], expanded: Bool, bookmarked: Bool, fontSize: CGFloat, wrap: Bool, preview: String, previewHighlights: [TextHighlight],
                   toggle: @escaping () -> Void, mark: @escaping () -> Void, revealMatches: @escaping () -> Void) {
        self.row = row; self.rules = rules; self.expanded = expanded; self.bookmarked = bookmarked
        self.fontSize = fontSize; self.wrap = wrap; self.expandedPreview = preview
        self.previewHighlights = previewHighlights
        subviews.forEach { $0.removeFromSuperview() }
        if row.lines > 1 {
            let button = ActionButton(symbol: expanded ? "chevron.down" : "chevron.right", help: expanded ? "Collapse this entry’s stack-trace preview. Space also toggles the selected entry." : "Expand this \(row.lines)-line entry to preview its stack trace. Select it for full details below.", action: toggle)
            addSubview(button); disclosure = button
        } else { disclosure = nil }
        let button = ActionButton(symbol: bookmarked ? "bookmark.fill" : "bookmark", help: bookmarked ? "Remove this entry from bookmarks. ⌘B toggles the selected entry." : "Bookmark this entry for later. Use the bookmark filter to show saved entries; ⌘B toggles the selected entry.", action: mark)
        button.contentTintColor = bookmarked ? Palette.highlights[0] : Palette.mutedNS.withAlphaComponent(0.65)
        addSubview(button); bookmark = button
        let matches = row.matching_rules.filter { rules.indices.contains($0) && rules[$0].enabled && !rules[$0].text.isEmpty }
        matchBadge = nil
        if let first = matches.first {
            let names = matches.map { rules[$0].text }
            let help = "Highlight terms found in this entry: \(names.joined(separator: ", ")). Click to show the matching lines, including hidden stack traces and context. Live updates continue while you read."
            let badge = ActionButton(symbol: "highlighter", help: help, action: revealMatches)
            badge.imagePosition = .imageLeading
            badge.title = names.count == 1 ? "\(String(names[0].prefix(15))) matched" : "\(names.count) terms matched"
            let title = NSMutableAttributedString(string: "")
            if matches.count > 1 {
                for index in matches.prefix(3) {
                    title.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: Palette.highlights[rules[index].colour % Palette.highlights.count], .font: NSFont.systemFont(ofSize: 8)]))
                }
            }
            let colour = Palette.highlights[rules[first].colour % Palette.highlights.count]
            title.append(NSAttributedString(string: badge.title, attributes: [.foregroundColor: colour, .font: NSFont.systemFont(ofSize: 10, weight: .medium)]))
            badge.attributedTitle = title
            badge.contentTintColor = colour
            badge.setAccessibilityLabel("Show matching lines for \(names.joined(separator: ", "))")
            addSubview(badge); matchBadge = badge
        }
        setAccessibilityElement(true)
        setAccessibilityLabel("Line \(row.line), \(row.level), \(row.time), \(row.message)\(matches.isEmpty ? "" : ", \(matches.count) highlight terms matched")")
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        disclosure?.frame = NSRect(x: 58, y: 12, width: 14, height: 14)
        bookmark?.frame = NSRect(x: 76, y: 11, width: 15, height: 16)
        matchBadge?.frame = wrap ? NSRect(x: 103, y: 34, width: 176, height: 20) : NSRect(x: max(295, bounds.width - 170), y: 8, width: 155, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        let smallFont = NSFont.monospacedSystemFont(ofSize: min(fontSize - 1, 12), weight: .regular)
        let line = NSString(string: "\(row.line)")
        line.draw(at: NSPoint(x: max(8, 49 - line.size(withAttributes: [.font: smallFont]).width), y: 12), withAttributes: [.font: smallFont, .foregroundColor: Palette.mutedNS])
        if wrap, row.lines > 1 {
            NSString(string: "+\(row.lines - 1)").draw(at: NSPoint(x: 18, y: 33), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular), .foregroundColor: Palette.mutedNS])
        }
        NSString(string: row.time).draw(at: NSPoint(x: 104, y: 12), withAttributes: [.font: smallFont, .foregroundColor: Palette.mutedNS])
        let colour = NSColor(Palette.level(row.level))
        colour.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: NSRect(x: 210, y: 9, width: 69, height: 22), xRadius: 4, yRadius: 4).fill()
        let level = NSString(string: row.level)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium), .foregroundColor: colour]
        level.draw(at: NSPoint(x: 243 - level.size(withAttributes: attributes).width / 2, y: 13), withAttributes: attributes)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 287, y: 0, width: max(0, bounds.width - 300), height: bounds.height)).addClip()
        let message = NSMutableAttributedString(attributedString: Syntax.attributed(row.message, highlights: row.highlights, rules: rules, fontSize: fontSize))
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4
        paragraph.lineBreakMode = wrap ? .byWordWrapping : .byClipping
        message.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: message.length))
        message.draw(with: NSRect(x: 288, y: 10, width: max(100, bounds.width - 308 - (!wrap && matchBadge != nil ? 175 : 0)), height: baseHeight - 15),
                     options: wrap ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.truncatesLastVisibleLine])
        if expanded {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 3
            let body = NSMutableAttributedString(attributedString: Syntax.attributed(expandedPreview, highlights: previewHighlights, rules: rules, fontSize: fontSize - 1))
            body.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: body.length))
            body.draw(in: NSRect(x: 300, y: baseHeight + 3, width: max(100, bounds.width - 320), height: bounds.height - baseHeight - 10))
        }
        NSGraphicsContext.restoreGraphicsState()
        if expanded {
            NSColor(Palette.accent).withAlphaComponent(0.35).setFill()
            NSRect(x: 288, y: baseHeight + 3, width: 2, height: max(0, bounds.height - baseHeight - 16)).fill()
        }
        Palette.mutedNS.withAlphaComponent(0.14).setFill()
        NSRect(x: 100, y: bounds.height - 1, width: bounds.width - 100, height: 0.5).fill()
    }
}

private final class LogTableRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Palette.selectionNS.setFill()
        bounds.fill()
        NSColor(Palette.accent).setFill()
        NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
    }
}

final class NativeTable: NSTableView {
    var copyEntry: (() -> Void)?
    var toggleExpanded: (() -> Void)?
    var browseOlderEntries: (() -> Void)?
    @objc func copy(_ sender: Any?) { copyEntry?() }
    override func mouseDown(with event: NSEvent) {
        // Hold the viewport before AppKit selects a row or resizes its details.
        if row(at: convert(event.locationInWindow, from: nil)) >= 0 { browseOlderEntries?() }
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if [125, 116, 115].contains(event.keyCode) { browseOlderEntries?() }
        if event.keyCode == 49 || event.keyCode == 124 || event.keyCode == 123 { toggleExpanded?() }
        else { super.keyDown(with: event) }
    }
}

struct LogTable: NSViewRepresentable {
    @ObservedObject var workspace: Workspace

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Palette.backgroundNS
        scroll.drawsBackground = true
        let table = NativeTable()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.isEditable = false
        column.width = 1200; column.minWidth = 700
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = Palette.backgroundNS
        table.intercellSpacing = .zero
        table.rowHeight = 38
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.inspectEntry(_:))
        table.toolTip = "Click an entry to hold your reading position while live updates continue. Double-click to inspect it in a separate, resizable window. Jump to live resumes auto-scroll."
        table.copyEntry = { workspace.copySelected() }
        table.browseOlderEntries = { if workspace.autoScroll { workspace.autoScroll = false } }
        table.toggleExpanded = {
            guard let position = workspace.selectedPosition, let row = workspace.results?.row(position), row.lines > 1 else { return }
            if workspace.expanded.contains(position) { workspace.expanded.remove(position) }
            else { workspace.expanded.insert(position) }
        }
        scroll.documentView = table
        context.coordinator.table = table
        context.coordinator.observeUserScrolling(in: scroll)
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObservingUserScrolling()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.workspace = workspace
        guard let table = coordinator.table else { return }
        table.backgroundColor = Palette.backgroundNS
        scroll.backgroundColor = Palette.backgroundNS
        table.tableColumns.first?.width = max(700, scroll.contentSize.width)
        coordinator.updating = true
        defer { coordinator.updating = false }
        if coordinator.revision != workspace.revision {
            coordinator.revision = workspace.revision
            coordinator.heights.removeAll()
            for position in workspace.expanded {
                if let row = workspace.results?.row(position) { coordinator.heights[position] = coordinator.baseHeight + 18 + CGFloat(min(row.lines - 1, 8)) * (workspace.fontSize + 6) }
            }
            table.reloadData()
        }
        if coordinator.expanded != workspace.expanded {
            let changed = coordinator.expanded.symmetricDifference(workspace.expanded).filter { $0 < table.numberOfRows }
            coordinator.expanded = workspace.expanded
            for position in changed {
                if workspace.expanded.contains(position), let row = workspace.results?.row(position) {
                    coordinator.heights[position] = coordinator.baseHeight + 18 + CGFloat(min(row.lines - 1, 8)) * (workspace.fontSize + 6)
                } else { coordinator.heights.removeValue(forKey: position) }
            }
            let rows = IndexSet(changed)
            table.noteHeightOfRows(withIndexesChanged: rows)
            table.reloadData(forRowIndexes: table.rows(in: scroll.documentVisibleRect).indexSet, columnIndexes: IndexSet(integer: 0))
        }
        if let position = workspace.selectedPosition, table.selectedRow != position, position < table.numberOfRows {
            table.selectRowIndexes(IndexSet(integer: position), byExtendingSelection: false)
        } else if workspace.selectedPosition == nil, table.selectedRow >= 0 {
            table.deselectAll(nil)
        }
        if let target = workspace.scrollTarget, target >= 0, target < table.numberOfRows {
            table.layoutSubtreeIfNeeded()
            table.scrollRowToVisible(target)
            DispatchQueue.main.async { if workspace.scrollTarget == target { workspace.scrollTarget = nil } }
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var workspace: Workspace
        weak var table: NativeTable?
        var revision: UUID?
        var expanded: Set<Int> = []
        var heights: [Int: CGFloat] = [:]
        var updating = false
        var baseHeight: CGFloat { workspace.wrapMessages ? max(60, workspace.fontSize * 3.2 + 12) : max(38, workspace.fontSize * 2 + 14) }
        init(workspace: Workspace) { self.workspace = workspace }
        deinit { stopObservingUserScrolling() }

        func observeUserScrolling(in scroll: NSScrollView) {
            stopObservingUserScrolling()
            NotificationCenter.default.addObserver(self, selector: #selector(userDidScroll(_:)),
                name: NSScrollView.didLiveScrollNotification, object: scroll)
            scroll.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(viewportDidResize(_:)),
                name: NSView.frameDidChangeNotification, object: scroll.contentView)
        }

        func stopObservingUserScrolling() {
            NotificationCenter.default.removeObserver(self, name: NSScrollView.didLiveScrollNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        }

        @objc private func viewportDidResize(_ notification: Notification) {
            // SwiftUI applies the final scroll-view size after updateNSView.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.workspace.follow, self.workspace.autoScroll,
                      let table = self.table, table.numberOfRows > 0 else { return }
                table.layoutSubtreeIfNeeded()
                table.scrollRowToVisible(table.numberOfRows - 1)
            }
        }

        @objc private func userDidScroll(_ notification: Notification) {
            guard let scroll = notification.object as? NSScrollView else { return }
            guard !updating, workspace.autoScroll, let table, table.numberOfRows > 0 else { return }
            // AppKit sends this only for user scrolling, including legacy mice
            // and scrollbar dragging; our own jumps and reloads leave Live alone.
            if table.rect(ofRow: table.numberOfRows - 1).maxY - scroll.documentVisibleRect.maxY > 2 {
                workspace.autoScroll = false
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { workspace.summary?.visible ?? 0 }
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            heights[row] ?? baseHeight
        }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { LogTableRow() }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row position: Int) -> NSView? {
            guard let row = workspace.results?.row(position) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("logCell")
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? LogCell ?? LogCell()
            cell.identifier = identifier
            var preview = row.preview.replacingOccurrences(of: "\\\\", with: "\\")
            if workspace.expanded.contains(position), let detail = workspace.results?.row(position, detail: true), let exception = detail.preferredException {
                let application = exception.hasProjectFrames ? exception.frames.filter(\.application) : []
                preview = (application.isEmpty ? Array(exception.frames.prefix(4)) : Array(application.prefix(4))).map { frame in
                    "#\(frame.number) \(frame.shortFile)\(frame.line.map { ":\($0)" } ?? "")\n   \(frame.call)"
                }.joined(separator: "\n")
            }
            cell.configure(row: row, rules: workspace.rules, expanded: workspace.expanded.contains(position),
                           bookmarked: workspace.active?.bookmarks.contains(row.id) ?? false,
                           fontSize: workspace.fontSize, wrap: workspace.wrapMessages, preview: preview,
                           previewHighlights: workspace.expanded.contains(position) ? workspace.results?.highlights(in: preview) ?? [] : [], toggle: { [weak self] in
                guard let self else { return }
                if self.workspace.expanded.contains(position) { self.workspace.expanded.remove(position) }
                else { self.workspace.expanded.insert(position) }
            }, mark: { [weak self] in self?.workspace.toggleBookmark(row.id) },
            revealMatches: { [weak self] in self?.workspace.showHighlightMatches(position) })
            return cell
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table, table.selectedRow >= 0 else { return }
            if workspace.autoScroll { workspace.autoScroll = false }
            workspace.select(table.selectedRow)
        }
        @objc func inspectEntry(_ sender: NSTableView) {
            guard sender.clickedRow >= 0, sender.clickedRow < sender.numberOfRows else { return }
            workspace.openEntryWindow(sender.clickedRow)
        }
    }
}

private extension NSRange {
    var indexSet: IndexSet { location == NSNotFound ? IndexSet() : IndexSet(integersIn: location..<(location + length)) }
}

struct DetailText: NSViewRepresentable {
    let row: LogRow
    let rules: [HighlightRule]
    var pretty: Bool
    var contentOverride: String? = nil
    var fontSize: Double = 13
    var appearanceToken = ""
    var results: LogResults? = nil
    var highlighter: TextHighlighter? = nil
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 18, height: 16)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.minSize = .zero; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = text
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        var content = contentOverride ?? row.raw
        var highlights = contentOverride == nil ? row.highlights : []
        if pretty { content = MessageContent.read(content).formatted }
        if let highlighter { highlights = highlighter.highlights(in: content) }
        else if contentOverride != nil || pretty { highlights = results?.highlights(in: content) ?? [] }
        if text.string != content || context.coordinator.ruleIDs != rules || context.coordinator.fontSize != fontSize || context.coordinator.appearance != appearanceToken || context.coordinator.pretty != pretty || context.coordinator.highlightRanges != highlights {
            let attributed = NSMutableAttributedString(attributedString: Syntax.attributed(content, highlights: highlights, rules: rules, fontSize: fontSize))
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 5
            attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attributed.length))
            text.textStorage?.setAttributedString(attributed)
            context.coordinator.ruleIDs = rules
            context.coordinator.fontSize = fontSize
            context.coordinator.appearance = appearanceToken
            context.coordinator.pretty = pretty
            context.coordinator.highlightRanges = highlights
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    class Coordinator {
        var ruleIDs: [HighlightRule] = []
        var fontSize: Double = 0
        var appearance = ""
        var pretty = false
        var highlightRanges: [TextHighlight] = []
    }
}
