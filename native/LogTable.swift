import AppKit
import SwiftUI

// The SwiftUI header and AppKit rows must use the same column positions.
enum LogColumns {
    static let lineRight: CGFloat = 49
    static let timeX: CGFloat = 104
    static let levelX: CGFloat = 210
    static let levelWidth: CGFloat = 80
    static let messageX: CGFloat = 360
}

enum Syntax {
    static func highlightColour(_ highlight: TextHighlight, rules: [HighlightRule]) -> NSColor {
        guard rules.indices.contains(highlight.rule) else { return Palette.highlights[0] }
        return Palette.highlights[rules[highlight.rule].colour % Palette.highlights.count]
    }
    static func highlightBackgroundColour(_ highlight: TextHighlight, rules: [HighlightRule]) -> NSColor {
        guard rules.indices.contains(highlight.rule) else { return Palette.highlightBackgrounds[0] }
        return Palette.highlightBackgrounds[rules[highlight.rule].colour % Palette.highlightBackgrounds.count]
    }
    static let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let patterns: [(NSRegularExpression, NSColor)] = [
        (#"\b(?:true|false|null|nil)\b"#, Palette.native(light: 0x704B9A, dark: 0xD0B6E2)),
        (#"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, Palette.native(light: 0x3B5E87, dark: 0xBCCEE3)),
        (#"\"(?:[^\"\\]|\\.)*\"|'[^']*'"#, Palette.native(light: 0x3B672E, dark: 0xB0CCA9)),
        (#"\b(?:[A-Za-z_][A-Za-z0-9_]*)(?=\s*[=:])"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"\"(?:[^\"\\]|\\.)*\"(?=\s*:)"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"(?<=<)[\p{L}_:][\p{L}\p{N}_.:-]*|(?<=</)[\p{L}_:][\p{L}\p{N}_.:-]*"#, Palette.native(light: 0x704B9A, dark: 0xD0B6E2)),
        (#"(?<![\p{L}\p{N}_.:-])[\p{L}_:][\p{L}\p{N}_.:-]*(?=\s*=)"#, Palette.native(light: 0x206871, dark: 0x99CFD0)),
        (#"&(?:#[0-9]+|#x[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#, Palette.native(light: 0x805600, dark: 0xE7CC8B)),
        (#"<!--[\s\S]*?(?:-->|$)|<!\[CDATA\[|\]\]>|<\?[\s\S]*?(?:\?>|$)"#, Palette.mutedNS)
    ].compactMap { pattern, colour in (try? NSRegularExpression(pattern: pattern)).map { ($0, colour) } }

    static func tokenRanges(in text: String) -> [[NSRange]] {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return patterns.map { regex, _ in
            var ranges: [NSRange] = []
            regex.enumerateMatches(in: text, range: range) { match, _, _ in
                if let match { ranges.append(match.range) }
            }
            return ranges
        }
    }

    fileprivate static func intersections(_ ranges: [NSRange], with range: NSRange) -> [NSRange] {
        var lower = 0
        var upper = ranges.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if NSMaxRange(ranges[middle]) <= range.location { lower = middle + 1 }
            else { upper = middle }
        }
        var matches: [NSRange] = []
        while lower < ranges.count, ranges[lower].location < NSMaxRange(range) {
            let overlap = NSIntersectionRange(ranges[lower], range)
            matches.append(NSRange(location: overlap.location - range.location, length: overlap.length))
            lower += 1
        }
        return matches
    }

    static func attributed(_ text: String, highlights: [TextHighlight] = [], rules: [HighlightRule] = [], fontSize: CGFloat = 13, textColour: NSColor = Palette.textNS, tokenRanges: [[NSRange]]? = nil, offset: Int = 0) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), .foregroundColor: textColour
        ])
        let range = NSRange(location: 0, length: result.length)
        for (index, pattern) in patterns.enumerated() {
            let (regex, colour) = pattern
            if let tokenRanges {
                for match in intersections(tokenRanges[index], with: NSRange(location: offset, length: result.length)) {
                    result.addAttribute(.foregroundColor, value: colour, range: match)
                }
            } else {
                regex.enumerateMatches(in: text, range: range) { match, _, _ in
                    if let match { result.addAttribute(.foregroundColor, value: colour, range: match.range) }
                }
            }
        }
        for highlight in highlights where rules.indices.contains(highlight.rule) && highlight.start + highlight.length <= result.length {
            let colour = highlightColour(highlight, rules: rules)
            let range = NSRange(location: highlight.start, length: highlight.length)
            result.addAttributes([.backgroundColor: highlightBackgroundColour(highlight, rules: rules), .foregroundColor: colour], range: range)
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

private final class SourceLinkButton: NSButton {
    var openSource: (() -> Void)?
    init(reference: SourceReference, frame: NSRect, openSource: @escaping () -> Void) {
        super.init(frame: frame)
        title = ""
        isBordered = false
        toolTip = "Open \(reference.location.path):\(reference.location.line) in VS Code"
        setAccessibilityLabel(toolTip)
        target = self
        action = #selector(openFile)
        self.openSource = openSource
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    @objc private func openFile() { openSource?() }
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
    var groupBadge: ActionButton?
    private var groupCountLabel: String {
        guard let row else { return "" }
        let count = row.group_count < 1000 ? Format.count(row.group_count)
            : row.group_count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
        return "(\(count)x)"
    }
    private var groupBadgeWidth: CGFloat {
        guard let row, row.group_count > 1 else { return 0 }
        return min(54, ceil((groupCountLabel as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).width) + 20)
    }
    private var messageReferences: [SourceReference] = []
    private var displayedMessage = ""
    private var preparedMessage: NSAttributedString?
    private var preparedMessageSize: NSSize?
    private var previewReferences: [SourceReference] = []
    private var sourceButtons: [SourceLinkButton] = []
    private var sourceButtonsSize: NSSize?
    private var openSource: ((SourceLocation) -> Void)?
    override var isFlipped: Bool { true }

    func configure(row: LogRow, rules: [HighlightRule], expanded: Bool, bookmarked: Bool, fontSize: CGFloat, wrap: Bool, preview: String, previewHighlights: [TextHighlight],
                   previewReferences: [SourceReference], openSource: @escaping (SourceLocation) -> Void,
                   toggle: @escaping () -> Void, mark: @escaping () -> Void, revealMatches: @escaping () -> Void,
                   toggleGroup: @escaping () -> Void) {
        self.row = row; self.rules = rules; self.expanded = expanded; self.bookmarked = bookmarked
        self.fontSize = fontSize; self.wrap = wrap; self.expandedPreview = preview
        self.previewHighlights = previewHighlights
        preparedMessage = nil
        preparedMessageSize = nil
        self.previewReferences = previewReferences
        self.openSource = openSource
        sourceButtonsSize = nil
        subviews.forEach { $0.removeFromSuperview() }
        if row.lines > 1 || row.time_group {
            let button = ActionButton(symbol: expanded ? "chevron.down" : "chevron.right", help: row.time_group ? "Read all \(Format.count(row.group_count)) entries at this timestamp together with separators." : expanded ? "Collapse this entry’s stack-trace preview. Space also toggles the selected entry." : "Expand this \(row.lines)-line entry to preview its stack trace. Select it for full details below.", action: toggle)
            addSubview(button); disclosure = button
        } else { disclosure = nil }
        let button = ActionButton(symbol: bookmarked ? "bookmark.fill" : "bookmark", help: bookmarked ? "Remove this entry from bookmarks. ⌘B toggles the selected entry." : "Bookmark this entry for later. Use the bookmark filter to show saved entries; ⌘B toggles the selected entry.", action: mark)
        button.contentTintColor = bookmarked ? Palette.highlights[0] : Palette.mutedNS.withAlphaComponent(0.65)
        addSubview(button); bookmark = button
        groupBadge = nil
        if row.group_count > 1 && !row.isGroupChild {
            let action = row.time_group ? "Read" : row.group_expanded ? "Collapse" : "Expand"
            let help = row.time_group ? "Read all \(Format.count(row.group_count)) entries within this second together, with separators showing each exact time and millisecond difference from the first entry. Messages and levels may differ." : "\(action) \(Format.count(row.group_count)) identical entries at the same date and time, including milliseconds. Occurrences appear together below this row."
            let badge = ActionButton(symbol: row.time_group ? "text.alignleft" : row.group_expanded ? "chevron.down" : "chevron.right", help: help, action: toggleGroup)
            badge.imagePosition = .imageLeading
            badge.imageHugsTitle = true
            badge.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 7, weight: .medium)
            badge.title = groupCountLabel
            badge.attributedTitle = NSAttributedString(string: badge.title, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: Palette.mutedNS])
            badge.contentTintColor = Palette.mutedNS
            badge.wantsLayer = true
            badge.layer?.backgroundColor = Palette.mutedNS.withAlphaComponent(0.06).cgColor
            badge.layer?.cornerRadius = 4
            badge.setAccessibilityLabel("\(action) \(Format.count(row.group_count)) \(row.time_group ? "entries at the same time" : "identical entries")")
            badge.setAccessibilityValue(row.group_expanded ? "Expanded" : "Grouped")
            addSubview(badge); groupBadge = badge
        }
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
        setAccessibilityLabel("Line \(row.line), \(row.level), \(row.day) \(row.time), \(row.message)\(row.time_group ? ", \(row.group_count) entries at the same time, merged" : row.isGroupChild ? ", occurrence \(row.group_ordinal) of \(row.group_count)" : row.group_count > 1 ? ", \(row.group_count) identical entries, \(row.group_expanded ? "expanded" : "grouped")" : "")\(matches.isEmpty ? "" : ", \(matches.count) highlight terms matched")")
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        disclosure?.frame = NSRect(x: 58, y: 12, width: 14, height: 14)
        bookmark?.frame = NSRect(x: 76, y: 11, width: 15, height: 16)
        groupBadge?.frame = NSRect(x: LogColumns.messageX - 8 - groupBadgeWidth, y: 11, width: groupBadgeWidth, height: 18)
        matchBadge?.frame = wrap ? NSRect(x: 103, y: 34, width: 176, height: 20) : NSRect(x: max(295, bounds.width - 170), y: 8, width: 155, height: 24)
        // Adding and removing controls invalidates the containing window's
        // constraints. Keep them stable on repeated layout passes so AppKit can
        // finish laying out the log when a file contains source references.
        guard sourceButtonsSize != bounds.size else { return }
        sourceButtonsSize = bounds.size
        sourceButtons.forEach { $0.removeFromSuperview() }
        sourceButtons = []
        guard row != nil else { return }
        prepareMessage()
        addSourceButtons(text: displayedMessage, references: messageReferences, rect: messageRect, size: fontSize, spacing: 4, wraps: wrap)
        if expanded {
            addSourceButtons(text: expandedPreview, references: previewReferences, rect: previewRect, size: fontSize - 1, spacing: 3, wraps: true)
        }
    }

    private var messageRect: NSRect {
        NSRect(x: LogColumns.messageX, y: 10, width: max(0, bounds.width - LogColumns.messageX - 20 - (!wrap && matchBadge != nil ? 175 : 0)), height: baseHeight - 15)
    }

    private func prepareMessage() {
        guard let row, preparedMessageSize != messageRect.size else { return }
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let advance = max(1, (" " as NSString).size(withAttributes: [.font: font]).width)
        let columns = max(1, Int(ceil(messageRect.width / advance)))
        let lineHeight = max(1, font.ascender - font.descender + font.leading + 4)
        let lines = wrap ? max(1, Int(ceil(messageRect.height / lineHeight))) : 1
        // Keep a spare line for native wrapping and tail truncation. Full entry
        // text, hidden highlight matches, copy and export still use the original.
        let limit = (columns + 1) * (lines + 1)
        let prefix = row.message.prefix(limit)
        displayedMessage = String(prefix)
        let visibleRange = NSRange(location: 0, length: displayedMessage.utf16.count)
        let highlights = row.highlights.compactMap { highlight -> TextHighlight? in
            let overlap = NSIntersectionRange(NSRange(location: highlight.start, length: highlight.length), visibleRange)
            guard overlap.length > 0 else { return nil }
            return TextHighlight(start: overlap.location, length: overlap.length, rule: highlight.rule)
        }
        if prefix.endIndex < row.message.endIndex { displayedMessage += "…" }
        messageReferences = SourceReference.find(in: displayedMessage)
        let message = NSMutableAttributedString(attributedString: Syntax.attributed(displayedMessage, highlights: highlights, rules: rules, fontSize: fontSize))
        for match in row.search_matches {
            let overlap = NSIntersectionRange(NSRange(location: match.start, length: match.length), visibleRange)
            if overlap.length > 0 {
                message.addAttributes([
                    .backgroundColor: Palette.highlightBackgrounds[0], .foregroundColor: Palette.highlights[0]
                ], range: overlap)
            }
        }
        SourceReference.addLinks(to: message, references: messageReferences)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.lineBreakMode = wrap ? .byWordWrapping : .byClipping
        message.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: message.length))
        preparedMessage = message
        preparedMessageSize = messageRect.size
    }

    private var previewRect: NSRect {
        NSRect(x: LogColumns.messageX + 12, y: baseHeight + 3, width: max(0, bounds.width - LogColumns.messageX - 32), height: max(0, bounds.height - baseHeight - 10))
    }

    private func addSourceButtons(text: String, references: [SourceReference], rect: NSRect, size: CGFloat, spacing: CGFloat, wraps: Bool) {
        guard !references.isEmpty, rect.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        paragraph.lineBreakMode = wraps ? .byWordWrapping : .byClipping
        let storage = NSTextStorage(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), .paragraphStyle: paragraph])
        let manager = NSLayoutManager()
        let container = NSTextContainer(containerSize: rect.size)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let visible = manager.glyphRange(for: container)
        for reference in references {
            let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: reference.range, actualCharacterRange: nil), visible)
            guard glyphs.length > 0 else { continue }
            manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { [self] area, _ in
                let frame = area.offsetBy(dx: rect.minX, dy: rect.minY).intersection(rect).intersection(self.bounds)
                guard !frame.isEmpty else { return }
                let button = SourceLinkButton(reference: reference, frame: frame) { [weak self] in self?.openSource?(reference.location) }
                self.addSubview(button)
                self.sourceButtons.append(button)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        if row.group_expanded && row.group_count > 1 {
            let left = LogColumns.messageX - 62
            NSColor(Palette.accent).withAlphaComponent(0.035).setFill()
            NSRect(x: left, y: 0, width: max(0, bounds.width - left - 12), height: bounds.height).fill()
            NSColor(Palette.accent).withAlphaComponent(0.30).setStroke()
            let guide = NSBezierPath()
            let x = LogColumns.messageX - 58
            if row.isGroupChild {
                guide.move(to: NSPoint(x: x, y: 0))
                guide.line(to: NSPoint(x: x, y: row.group_ordinal == row.group_count ? 20 : bounds.height))
                guide.move(to: NSPoint(x: x, y: 20))
                guide.line(to: NSPoint(x: x + 10, y: 20))
                let ordinal = "\(Format.count(row.group_ordinal))" as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: Palette.mutedNS]
                ordinal.draw(in: NSRect(x: x + 15, y: 14, width: LogColumns.messageX - x - 23, height: 14), withAttributes: attributes)
            } else {
                guide.move(to: NSPoint(x: x, y: 29))
                guide.line(to: NSPoint(x: x, y: bounds.height))
            }
            guide.stroke()
        }
        let smallFont = NSFont.monospacedSystemFont(ofSize: min(fontSize - 1, 12), weight: .regular)
        let line = NSString(string: "\(row.line)")
        line.draw(at: NSPoint(x: max(8, LogColumns.lineRight - line.size(withAttributes: [.font: smallFont]).width), y: 12), withAttributes: [.font: smallFont, .foregroundColor: Palette.mutedNS])
        if wrap, row.lines > 1 {
            NSString(string: "+\(row.lines - 1)").draw(at: NSPoint(x: 18, y: 33), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular), .foregroundColor: Palette.mutedNS])
        }
        NSString(string: row.time).draw(at: NSPoint(x: LogColumns.timeX, y: row.timestamp == nil ? 12 : 5), withAttributes: [.font: smallFont, .foregroundColor: Palette.mutedNS])
        NSString(string: row.day).draw(at: NSPoint(x: LogColumns.timeX, y: 22), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular), .foregroundColor: Palette.mutedNS])
        let colour = NSColor(Palette.level(row.level))
        colour.withAlphaComponent(0.14).setFill()
        let level = NSString(string: row.level.lowercased().capitalized)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: colour]
        let size = level.size(withAttributes: attributes)
        let width = min(LogColumns.levelWidth, max(48, ceil(size.width) + 20))
        let levelRect = NSRect(x: LogColumns.levelX + (LogColumns.levelWidth - width) / 2, y: 9, width: width, height: 23)
        NSBezierPath(roundedRect: levelRect, xRadius: 11.5, yRadius: 11.5).fill()
        level.draw(at: NSPoint(x: levelRect.midX - size.width / 2, y: levelRect.midY - size.height / 2), withAttributes: attributes)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: LogColumns.messageX - 1, y: 0, width: max(0, bounds.width - LogColumns.messageX - 12), height: bounds.height)).addClip()
        prepareMessage()
        preparedMessage?.draw(with: messageRect,
                     options: wrap ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.truncatesLastVisibleLine])
        if expanded {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 3
            let body = NSMutableAttributedString(attributedString: Syntax.attributed(expandedPreview, highlights: previewHighlights, rules: rules, fontSize: fontSize - 1))
            SourceReference.addLinks(to: body, references: previewReferences)
            body.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: body.length))
            body.draw(in: previewRect)
        }
        NSGraphicsContext.restoreGraphicsState()
        if expanded {
            NSColor(Palette.accent).withAlphaComponent(0.35).setFill()
            NSRect(x: LogColumns.messageX, y: baseHeight + 3, width: 2, height: max(0, bounds.height - baseHeight - 16)).fill()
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
    var exportEntries: (() -> Void)?
    var inspectSelectedEntry: (() -> Void)?
    var toggleExpanded: (() -> Void)?
    var browseOlderEntries: (() -> Void)?
    var selectionFocus: Int?
    var navigatingBackwards = false
    @objc func copy(_ sender: Any?) { copyEntry?() }
    @objc private func exportSelection(_ sender: Any?) { exportEntries?() }
    @objc private func inspectSelection(_ sender: Any?) { inspectSelectedEntry?() }

    private func toggleControlSelection(with event: NSEvent) {
        toggleSelection(at: row(at: convert(event.locationInWindow, from: nil)))
    }

    func toggleSelection(at position: Int) {
        guard position >= 0, position < numberOfRows else { return }
        browseOlderEntries?()
        window?.makeFirstResponder(self)
        selectionFocus = position
        var selection = selectedRowIndexes
        if selection.contains(position) { selection.remove(position) }
        else { selection.insert(position) }
        selectRowIndexes(selection, byExtendingSelection: false)
    }

    override func mouseDown(with event: NSEvent) {
        // Hold the viewport before AppKit selects a row or resizes its details.
        selectionFocus = row(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.control) {
            toggleControlSelection(with: event)
            return
        }
        if let selectionFocus, selectionFocus >= 0 { browseOlderEntries?() }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        // Control-click is also available as an additive selection gesture.
        if event.buttonNumber == 0, event.modifierFlags.contains(.control) {
            toggleControlSelection(with: event)
        } else { super.rightMouseDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        selectionMenu(for: row(at: convert(event.locationInWindow, from: nil)))
    }

    func selectionMenu(for position: Int) -> NSMenu? {
        guard position >= 0, position < numberOfRows else { return nil }
        browseOlderEntries?()
        window?.makeFirstResponder(self)
        if !selectedRowIndexes.contains(position) {
            selectionFocus = position
            selectRowIndexes(IndexSet(integer: position), byExtendingSelection: false)
        }
        let count = selectedRowIndexes.count
        let menu = NSMenu()
        menu.autoenablesItems = false
        let copy = menu.addItem(withTitle: count == 1 ? "Copy Entry" : "Copy \(Format.count(count)) Entries", action: #selector(copy(_:)), keyEquivalent: "")
        copy.target = self
        let export = menu.addItem(withTitle: count == 1 ? "Export Entry to Log File…" : "Export \(Format.count(count)) Entries to Log File…", action: #selector(exportSelection(_:)), keyEquivalent: "")
        export.target = self
        if count == 1 {
            menu.addItem(.separator())
            let inspect = menu.addItem(withTitle: "Open Entry in Window", action: #selector(inspectSelection(_:)), keyEquivalent: "")
            inspect.target = self
        }
        return menu
    }

    override func keyDown(with event: NSEvent) {
        selectionFocus = nil
        navigatingBackwards = [126, 116, 115].contains(event.keyCode)
        if [125, 116, 115].contains(event.keyCode) { browseOlderEntries?() }
        if event.keyCode == 49 || event.keyCode == 124 || event.keyCode == 123 { toggleExpanded?() }
        else { super.keyDown(with: event) }
    }
}

struct LogTable: NSViewRepresentable {
    @ObservedObject var workspace: Workspace

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace) }
    func makeNSView(context: Context) -> LogTableContainer {
        let container = LogTableContainer()
        let scroll = container.scroll
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.backgroundColor = Palette.backgroundNS
        scroll.drawsBackground = true
        let table = NativeTable()
        table.style = .plain
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.isEditable = false
        column.width = 1200; column.minWidth = 700
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = Palette.backgroundNS
        table.intercellSpacing = .zero
        table.rowHeight = 38
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.inspectEntry(_:))
        table.toolTip = "Click to select an entry, Shift-click for a range, or Command/Control-click to toggle individual entries. Right-click to copy or export the selection. Double-click to inspect an entry in a separate window. Jump to live resumes auto-scroll."
        table.copyEntry = { workspace.copySelected() }
        table.exportEntries = { workspace.exportSelected() }
        table.inspectSelectedEntry = { if let position = workspace.selectedPosition { workspace.openEntryWindow(position) } }
        table.browseOlderEntries = { if workspace.autoScroll { workspace.autoScroll = false } }
        table.toggleExpanded = {
            guard let position = workspace.selectedPosition, let row = workspace.results?.row(position) else { return }
            if row.time_group { workspace.showEntryDetails(position); return }
            guard row.lines > 1 else { return }
            if workspace.expanded.contains(position) { workspace.expanded.remove(position) }
            else { workspace.expanded.insert(position) }
        }
        scroll.documentView = table
        context.coordinator.table = table
        context.coordinator.minimap = container.minimap
        container.minimap.beginNavigation = { [weak coordinator = context.coordinator] in coordinator?.workspace.autoScroll = false }
        container.minimap.navigate = { [weak coordinator = context.coordinator] fraction in coordinator?.navigateMinimap(to: fraction) }
        container.minimap.jumpToRow = { [weak coordinator = context.coordinator] row in coordinator?.jumpMinimap(to: row) }
        context.coordinator.observeUserScrolling(in: scroll)
        return container
    }

    static func dismantleNSView(_ container: LogTableContainer, coordinator: Coordinator) {
        coordinator.stopObservingUserScrolling()
    }

    func updateNSView(_ container: LogTableContainer, context: Context) {
        let scroll = container.scroll
        let coordinator = context.coordinator
        coordinator.workspace = workspace
        guard let table = coordinator.table else { return }
        container.showMinimap(workspace.minimapVisible)
        table.backgroundColor = Palette.backgroundNS
        scroll.backgroundColor = Palette.backgroundNS
        table.tableColumns.first?.width = max(700, scroll.contentSize.width)
        coordinator.updating = true
        defer { coordinator.updating = false }
        var groupingAnchor: (entryID: Int, offset: CGFloat)?
        if coordinator.groupingRevision != workspace.groupingRevision,
           let previous = coordinator.renderedResults, let table = coordinator.table {
            let topRow = max(0, table.row(at: NSPoint(x: 0, y: scroll.documentVisibleRect.minY)))
            if let id = coordinator.groupAnchorID ?? previous.entryID(at: topRow),
               let position = previous.position(forEntryID: id) {
                groupingAnchor = (id, table.rect(ofRow: position).minY - scroll.documentVisibleRect.minY)
            }
        }
        var geometryChanged = false
        if coordinator.revision != workspace.revision {
            geometryChanged = true
            coordinator.revision = workspace.revision
            coordinator.heights.removeAll()
            for position in workspace.expanded {
                if let row = workspace.results?.row(position) { coordinator.heights[position] = coordinator.baseHeight + 18 + CGFloat(min(row.lines - 1, 8)) * (workspace.fontSize + 6) }
            }
            table.reloadData()
        }
        if coordinator.expanded != workspace.expanded {
            geometryChanged = true
            let changed = coordinator.expanded.symmetricDifference(workspace.expanded).filter { $0 < table.numberOfRows }
            coordinator.expanded = workspace.expanded
            for position in changed {
                if workspace.expanded.contains(position), let row = workspace.results?.row(position) {
                    coordinator.heights[position] = coordinator.baseHeight + 18 + CGFloat(min(row.lines - 1, 8)) * (workspace.fontSize + 6)
                } else { coordinator.heights.removeValue(forKey: position) }
            }
            let rows = IndexSet(changed)
            // Finish resizing before reloading cells so reused views keep the correct height.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: rows)
            }
            table.reloadData(forRowIndexes: table.rows(in: scroll.documentVisibleRect).indexSet, columnIndexes: IndexSet(integer: 0))
        }
        if table.selectedRowIndexes != workspace.selectedPositions {
            table.selectRowIndexes(workspace.selectedPositions, byExtendingSelection: false)
        }
        if geometryChanged { table.tile() }
        if let anchor = groupingAnchor, let position = workspace.results?.position(forEntryID: anchor.entryID) {
            table.layoutSubtreeIfNeeded()
            let maximum = max(0, table.bounds.height - scroll.contentView.bounds.height)
            let y = min(maximum, max(0, table.rect(ofRow: position).minY - anchor.offset))
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            coordinator.groupAnchorID = nil
        } else if let target = workspace.scrollTarget, target >= 0, target < table.numberOfRows {
            table.layoutSubtreeIfNeeded()
            table.scrollRowToVisible(target)
            DispatchQueue.main.async { if workspace.scrollTarget == target { workspace.scrollTarget = nil } }
        }
        coordinator.renderedResults = workspace.results
        coordinator.groupingRevision = workspace.groupingRevision
        coordinator.updateMinimap()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var workspace: Workspace
        weak var table: NativeTable?
        weak var minimap: LogMinimap?
        var revision: UUID?
        var groupingRevision: UUID?
        var groupAnchorID: Int?
        var renderedResults: LogResults?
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
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(viewportDidScroll(_:)),
                name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            table?.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(viewportDidScroll(_:)),
                name: NSView.frameDidChangeNotification, object: table)
            NotificationCenter.default.addObserver(self, selector: #selector(viewportDidResize(_:)),
                name: NSView.frameDidChangeNotification, object: scroll.contentView)
        }

        func stopObservingUserScrolling() {
            NotificationCenter.default.removeObserver(self, name: NSScrollView.didLiveScrollNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        }

        @objc private func viewportDidScroll(_ notification: Notification) { updateMinimapViewport() }

        func updateMinimap() {
            guard let table else { return }
            var plainRow = 0
            while plainRow < table.numberOfRows, heights[plainRow] != nil { plainRow += 1 }
            let measuredBase = plainRow < table.numberOfRows ? table.rect(ofRow: plainRow).height : baseHeight
            let measured = heights.keys.filter { $0 < table.numberOfRows }.reduce(into: [Int: CGFloat]()) {
                $0[$1] = table.rect(ofRow: $1).height
            }
            minimap?.update(results: workspace.results, rules: workspace.rules, selectedRow: workspace.selectedPosition,
                            baseHeight: measuredBase, heights: measured)
            updateMinimapViewport()
        }

        func updateMinimapViewport() {
            guard let table, let scroll = table.enclosingScrollView,
                  table.numberOfRows > 0 else {
                minimap?.updateViewport(top: 0, height: 0, extent: 0)
                return
            }
            minimap?.updateViewport(top: scroll.contentView.bounds.minY, height: scroll.contentView.bounds.height,
                                    extent: table.bounds.height)
        }

        func navigateMinimap(to fraction: Double) {
            guard let table, let scroll = table.enclosingScrollView, table.numberOfRows > 0 else { return }
            let clip = scroll.contentView
            let y = max(0, table.bounds.height - clip.bounds.height) * min(1, max(0, fraction))
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
            updateMinimapViewport()
        }

        func jumpMinimap(to row: Int) {
            guard let table, let scroll = table.enclosingScrollView, row >= 0, row < table.numberOfRows else { return }
            let clip = scroll.contentView
            let maximum = max(0, table.bounds.height - clip.bounds.height)
            let y = min(maximum, max(0, table.rect(ofRow: row).midY - clip.bounds.height / 2))
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
            updateMinimapViewport()
        }

        @objc private func viewportDidResize(_ notification: Notification) {
            // SwiftUI applies the final scroll-view size after updateNSView.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.updateMinimapViewport() }
                self.table?.tile()
                self.updateMinimap()
                guard self.workspace.follow, self.workspace.autoScroll,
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
            var previewFrames: [LogFrame] = []
            if workspace.expanded.contains(position), let detail = workspace.results?.row(position, detail: true), let exception = detail.preferredException {
                let application = exception.hasProjectFrames ? exception.frames.filter(\.application) : []
                previewFrames = application.isEmpty ? Array(exception.frames.prefix(4)) : Array(application.prefix(4))
                preview = previewFrames.map { frame in
                    "#\(frame.number) \(frame.shortFile)\(frame.line.map { ":\($0)" } ?? "")\n   \(frame.call)"
                }.joined(separator: "\n")
            }
            let previewReferences: [SourceReference] = workspace.expanded.contains(position) ? SourceReference.find(in: preview).map { reference in
                guard let frame = previewFrames.first(where: { $0.shortFile == reference.location.path && $0.line == reference.location.line }) else { return reference }
                return SourceReference(range: reference.range, location: SourceLocation(path: frame.file, line: reference.location.line))
            } : []
            let logURL = workspace.active?.url
            cell.configure(row: row, rules: workspace.rules, expanded: workspace.expanded.contains(position),
                           bookmarked: workspace.active?.bookmarks.contains(row.id) ?? false,
                           fontSize: workspace.fontSize, wrap: workspace.wrapMessages, preview: preview,
                           previewHighlights: workspace.expanded.contains(position) ? workspace.results?.highlights(in: preview) ?? [] : [],
                           previewReferences: previewReferences, openSource: { [weak self] location in self?.workspace.openSource(location, relativeTo: logURL) }, toggle: { [weak self] in
                guard let self else { return }
                if row.time_group { self.workspace.showEntryDetails(position); return }
                if self.workspace.expanded.contains(position) { self.workspace.expanded.remove(position) }
                else { self.workspace.expanded.insert(position) }
            }, mark: { [weak self] in self?.workspace.toggleBookmark(row.id) },
            revealMatches: { [weak self] in self?.workspace.showHighlightMatches(position) },
            toggleGroup: { [weak self] in
                if row.time_group { self?.workspace.showEntryDetails(position); return }
                self?.groupAnchorID = row.group_id
                self?.workspace.toggleGroup(row.group_id)
            })
            return cell
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table else { return }
            if workspace.autoScroll { workspace.autoScroll = false }
            let selection = table.selectedRowIndexes
            let added = selection.subtracting(workspace.selectedPositions)
            let primary = table.selectionFocus.flatMap { selection.contains($0) ? $0 : nil }
                ?? (table.navigatingBackwards ? added.first : added.last)
            workspace.select(selection, primary: primary)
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

private final class DetailTextContainer: NSView {
    let scroll = NSScrollView()
    let finder = NSTextFinder()
    var performFind: ((NSTextFinder.Action) -> Void)?
    var changePage: ((Int) -> Void)?
    var jumpToHighlight: ((Bool) -> Void)?
    private let previous = NSButton(title: "Previous", target: nil, action: nil)
    private let next = NSButton(title: "Next", target: nil, action: nil)
    private let part = NSTextField(string: "1")
    private let total = NSTextField(labelWithString: "")
    private let controls = NSStackView()
    private let pagingControls = NSStackView()
    private let highlightControls = NSStackView()
    private let previousHighlight = NSButton(title: "Previous highlight", target: nil, action: nil)
    private let nextHighlight = NSButton(title: "Next highlight", target: nil, action: nil)
    private let highlightCount = NSTextField(labelWithString: "")
    private var controlsHeight: NSLayoutConstraint!
    private var page = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        previous.target = self; previous.action = #selector(previousPage(_:))
        next.target = self; next.action = #selector(nextPage(_:))
        part.target = self; part.action = #selector(selectPage(_:))
        previousHighlight.target = self; previousHighlight.action = #selector(previousMatch(_:))
        nextHighlight.target = self; nextHighlight.action = #selector(nextMatch(_:))
        previousHighlight.toolTip = "Jump to the previous highlighted match in this view, wrapping to the last match when necessary."
        nextHighlight.toolTip = "Jump to the next highlighted match in this view, including matches in other parts of a long entry."
        highlightCount.setAccessibilityLabel("Highlighted matches")
        part.setAccessibilityLabel("Message part")
        part.toolTip = "Enter a part number and press Return. Copy Entry copies the complete original entry."
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 18
        pagingControls.orientation = .horizontal
        pagingControls.alignment = .centerY
        pagingControls.spacing = 8
        highlightControls.orientation = .horizontal
        highlightControls.alignment = .centerY
        highlightControls.spacing = 8
        for view in [previous, NSTextField(labelWithString: "Part"), part, total, next] {
            pagingControls.addArrangedSubview(view)
        }
        for view in [previousHighlight, highlightCount, nextHighlight] { highlightControls.addArrangedSubview(view) }
        controls.addArrangedSubview(pagingControls)
        controls.addArrangedSubview(highlightControls)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        addSubview(controls)
        controlsHeight = controls.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: controls.topAnchor),
            controls.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor),
            controlsHeight, part.widthAnchor.constraint(equalToConstant: 56)
        ])
        showPage(0, count: 1)
        showHighlights(count: 0, current: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showPage(_ page: Int, count: Int) {
        self.page = page
        pagingControls.isHidden = count < 2
        part.integerValue = page + 1
        total.stringValue = "of \(count)"
        previous.isEnabled = page > 0
        next.isEnabled = page + 1 < count
        updateControlsVisibility()
    }

    func showHighlights(count: Int, current: Int?) {
        highlightControls.isHidden = count == 0
        highlightCount.stringValue = current.map { "\($0 + 1) of \(count) highlights" } ?? "\(count) \(count == 1 ? "highlight" : "highlights")"
        previousHighlight.isEnabled = count > 0
        nextHighlight.isEnabled = count > 0
        updateControlsVisibility()
    }

    private func updateControlsVisibility() {
        let hidden = pagingControls.isHidden && highlightControls.isHidden
        controls.isHidden = hidden
        controlsHeight.constant = hidden ? 0 : 36
    }

    @objc private func previousPage(_ sender: Any?) { changePage?(page - 1) }
    @objc private func nextPage(_ sender: Any?) { changePage?(page + 1) }
    @objc private func selectPage(_ sender: Any?) { changePage?(max(1, part.integerValue) - 1) }
    @objc private func previousMatch(_ sender: Any?) { jumpToHighlight?(true) }
    @objc private func nextMatch(_ sender: Any?) { jumpToHighlight?(false) }
}

private final class DetailTextView: NSTextView {
    var findAction: ((NSTextFinder.Action) -> Void)?
    override func performTextFinderAction(_ sender: Any?) {
        guard let item = sender as? NSValidatedUserInterfaceItem,
              let action = NSTextFinder.Action(rawValue: item.tag) else { return }
        findAction?(action)
    }
}

private final class DetailAnnotations: NSObject {
    let tokens: [[NSRange]]
    let references: [SourceReference]
    init(content: String, isCancelled: () -> Bool) {
        tokens = Syntax.tokenRanges(in: content)
        references = isCancelled() ? [] : SourceReference.find(in: content)
    }
}

struct DetailText: NSViewRepresentable {
    let row: LogRow
    let rules: [HighlightRule]
    var pretty: Bool
    var contentOverride: String? = nil
    var fontSize: Double = 13
    var appearanceToken = ""
    var initialHighlightRule: Int? = nil
    var entrySeparators = false
    var findRequest: UUID? = nil
    var preparedContent: MessageContent? = nil
    var openingSearch: EntrySearch? = nil
    var showRawForSearch: (() -> Void)? = nil
    var openSource: ((SourceLocation) -> Void)? = nil
    private static func container(in view: NSView) -> DetailTextContainer? {
        if let container = view as? DetailTextContainer { return container }
        return view.subviews.lazy.compactMap { container(in: $0) }.first
    }
    static func performFind(_ action: NSTextFinder.Action, in window: NSWindow) -> Bool {
        guard let view = window.contentView, let container = container(in: view) else { return false }
        container.performFind?(action)
        return true
    }
    static func findBarVisible(in window: NSWindow) -> Bool {
        guard let view = window.contentView else { return false }
        return container(in: view)?.scroll.isFindBarVisible == true
    }
    func makeNSView(context: Context) -> NSView {
        let container = DetailTextContainer(frame: .zero)
        let scroll = container.scroll
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Palette.readingBackgroundNS
        scroll.drawsBackground = true
        let text = DetailTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.delegate = context.coordinator
        text.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue]
        text.backgroundColor = Palette.readingBackgroundNS
        text.drawsBackground = true
        text.textContainerInset = NSSize(width: 18, height: 16)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.minSize = .zero; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        (text.textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = context.coordinator
        scroll.documentView = text
        context.coordinator.container = container
        context.coordinator.textView = text
        container.finder.client = context.coordinator
        container.finder.findBarContainer = scroll
        container.finder.isIncrementalSearchingEnabled = true
        container.finder.incrementalSearchingShouldDimContentView = false
        scroll.findBarPosition = .aboveContent
        container.performFind = { [weak coordinator = context.coordinator] action in coordinator?.performFind(action) }
        text.findAction = container.performFind
        context.coordinator.observeFinder(container.finder)
        container.changePage = { [weak coordinator = context.coordinator, weak text] page in
            guard let text else { return }
            coordinator?.showPage(page, in: text)
        }
        container.jumpToHighlight = { [weak coordinator = context.coordinator, weak text] backwards in
            guard let text else { return }
            coordinator?.jumpToHighlight(backwards: backwards, in: text)
        }
        return container
    }
    func updateNSView(_ view: NSView, context: Context) {
        guard let container = view as? DetailTextContainer,
              let text = container.scroll.documentView as? NSTextView else { return }
        context.coordinator.showRawForSearch = showRawForSearch
        context.coordinator.update(text, source: contentOverride ?? row.raw, pretty: pretty,
                                   rules: rules, fontSize: fontSize, appearance: appearanceToken,
                                   initialHighlightRule: initialHighlightRule, entrySeparators: entrySeparators, preparedContent: preparedContent, openingSearch: openingSearch)
        context.coordinator.openSource = openSource
        context.coordinator.requestFind(findRequest)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.pending?.cancel()
        coordinator.generation += 1
        if let container = view as? DetailTextContainer {
            container.finder.cancelFindIndicator()
            container.finder.client = nil
            container.finder.findBarContainer = nil
        }
    }

    final class Coordinator: NSObject, NSTextContentStorageDelegate, NSTextViewDelegate, NSTextFinderClient {
        private static let worker: OperationQueue = {
            let queue = OperationQueue()
            queue.name = "app.lumen.detail-text"
            queue.qualityOfService = .userInitiated
            queue.maxConcurrentOperationCount = 2
            return queue
        }()
        private static let annotations: NSCache<NSString, DetailAnnotations> = {
            let cache = NSCache<NSString, DetailAnnotations>()
            cache.countLimit = 12
            cache.totalCostLimit = 67_108_864
            return cache
        }()
        private var source: String?
        private var content: String?
        private var rules: [HighlightRule] = []
        private var tokenRanges: [[NSRange]] = []
        private var sourceReferences: [SourceReference] = []
        var openSource: ((SourceLocation) -> Void)?
        private var highlightRanges: [TextHighlight] = []
        private var navigationRanges: [NSRange] = []
        private var currentHighlight: Int?
        private var navigationSelection: NSRange?
        private var initialHighlightRule: Int?
        private var pages: [NSRange] = []
        private var pageOffset = 0
        private var annotationsReady = false
        private var finderObservation: NSKeyValueObservation?
        private var searchRanges: [NSRange] = []
        private var findRequest: UUID?
        private var pendingFind = false
        private var finderSelection: NSRange?
        fileprivate weak var textView: NSTextView?
        private var pretty = false
        fileprivate weak var container: DetailTextContainer?
        var fontSize: Double = 0
        var appearance = ""
        private var entrySeparators = false
        private var openingSearch: EntrySearch?
        private var openingRule: Int?
        private var pendingOpeningSearch = false
        var showRawForSearch: (() -> Void)?
        var pending: Operation?
        var generation = 0

        func update(_ text: NSTextView, source: String, pretty: Bool, rules: [HighlightRule], fontSize: Double, appearance: String, initialHighlightRule: Int? = nil, entrySeparators: Bool = false, preparedContent: MessageContent? = nil, openingSearch: EntrySearch? = nil) {
            if self.openingSearch?.id != openingSearch?.id {
                pendingOpeningSearch = openingSearch != nil
                self.openingSearch = openingSearch
            }
            openingRule = openingSearch == nil ? nil : rules.count
            let rules = rules + (openingSearch.map { [$0.colourRule] } ?? [])
            let sourceChanged = self.source != source || self.pretty != pretty
            let contentChanged = sourceChanged || self.rules != rules
            let styleChanged = self.fontSize != fontSize || self.appearance != appearance || self.entrySeparators != entrySeparators
            self.entrySeparators = entrySeparators
            let jumpChanged = self.initialHighlightRule != initialHighlightRule
            self.initialHighlightRule = initialHighlightRule
            self.fontSize = fontSize
            self.appearance = appearance
            guard contentChanged else {
                if styleChanged { refreshStyle() }
                if jumpChanged { jumpToInitialHighlight(in: text) }
                return
            }
            let existingContent = sourceChanged ? nil : content
            let readingPoint = (!sourceChanged || entrySeparators && self.pretty == pretty) && content != nil
                ? text.enclosingScrollView?.contentView.bounds.origin : nil
            self.source = source
            self.pretty = pretty
            self.rules = rules
            pending?.cancel()
            generation += 1
            let requestedGeneration = generation
            let work = BlockOperation()
            work.addExecutionBlock { [weak self, weak text, weak work] in
                guard work?.isCancelled == false else { return }
                let content = existingContent ?? (pretty ? (preparedContent ?? MessageContent.read(source)).formatted : source)
                guard work?.isCancelled == false else { return }
                let pages = Self.pageRanges(in: content)
                let termHighlights = TextHighlighter(rules: rules).highlights(in: content)
                let matches = openingSearch?.results.searchMatches(in: content) ?? []
                let openingRule = rules.count - 1
                let highlights = termHighlights + matches.map { TextHighlight(start: $0.start, length: $0.length, rule: openingRule) }
                let needsRaw = openingSearch != nil && matches.isEmpty && pretty
                    && !(openingSearch?.results.searchMatches(in: source).isEmpty ?? true)
                let ranges = Set(highlights.map { NSRange(location: $0.start, length: $0.length) })
                let navigation = ranges.sorted { left, right in
                    left.location == right.location ? left.length < right.length : left.location < right.location
                }
                let cached = Self.annotations.object(forKey: content as NSString)
                guard work?.isCancelled == false else { return }
                DispatchQueue.main.async {
                    guard let self, let text, self.generation == requestedGeneration else { return }
                    self.container?.finder.noteClientStringWillChange()
                    self.content = content
                    self.tokenRanges = cached?.tokens ?? []
                    self.sourceReferences = cached?.references ?? []
                    self.annotationsReady = cached != nil
                    self.highlightRanges = highlights
                    self.navigationRanges = navigation
                    self.pages = pages
                    if sourceChanged || text.string.isEmpty {
                        self.showPage(0, in: text)
                    } else {
                        self.refreshStyle()
                        self.container?.showHighlights(count: navigation.count, current: nil)
                    }
                    if let readingPoint, let scroll = text.enclosingScrollView {
                        scroll.contentView.scroll(to: readingPoint)
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                    self.jumpToInitialHighlight(in: text)
                    if needsRaw, self.pendingOpeningSearch, let reveal = self.showRawForSearch {
                        reveal()
                    } else {
                        self.revealOpeningSearch(in: text)
                    }
                    self.showPendingFind()
                }
                // Publish readable text first; index colours and links afterwards.
                guard cached == nil, work?.isCancelled == false else { return }
                let annotations = DetailAnnotations(content: content, isCancelled: { work?.isCancelled != false })
                guard work?.isCancelled == false else { return }
                let cost = content.utf8.count + annotations.tokens.reduce(0) { $0 + $1.count * 16 } + annotations.references.count * 128
                Self.annotations.setObject(annotations, forKey: content as NSString, cost: cost)
                DispatchQueue.main.async {
                    guard let self, self.generation == requestedGeneration else { return }
                    self.tokenRanges = annotations.tokens
                    self.sourceReferences = annotations.references
                    self.annotationsReady = true
                    self.refreshStyle()
                }
            }
            pending = work
            Self.worker.addOperation(work)
        }

        private func refreshStyle() {
            guard let text = textView, let content,
                  pageOffset <= (content as NSString).length else { return }
            var anchor = finderSelection ?? navigationSelection
            if anchor == nil, let manager = text.textLayoutManager,
               let viewport = manager.textViewportLayoutController.viewportRange,
               let document = manager.textContentManager {
                anchor = NSRange(location: pageOffset + document.offset(from: document.documentRange.location, to: viewport.location), length: 0)
            }
            install(text.string, in: text, replace: false)
            if let anchor, anchor.location >= pageOffset, anchor.location < pageOffset + text.string.utf16.count {
                text.scrollRangeToVisible(NSRange(location: anchor.location - pageOffset, length: min(anchor.length, text.string.utf16.count - (anchor.location - pageOffset))))
            }
        }

        func observeFinder(_ finder: NSTextFinder) {
            finderObservation = finder.observe(\.incrementalMatchRanges, options: [.new]) { [weak self] finder, _ in
                let ranges = finder.incrementalMatchRanges.map(\.rangeValue).sorted { $0.location < $1.location }
                DispatchQueue.main.async {
                    self?.searchRanges = ranges
                    self?.refreshStyle()
                }
            }
        }

        func requestFind(_ request: UUID?) {
            guard let request, request != findRequest else { return }
            findRequest = request
            pendingFind = true
            DispatchQueue.main.async { [weak self] in self?.showPendingFind() }
        }

        private func showPendingFind() {
            guard pendingFind, content != nil, textView?.window != nil else { return }
            pendingFind = false
            performFind(.showFindInterface)
        }

        func performFind(_ action: NSTextFinder.Action) {
            guard let container else { return }
            if !container.scroll.isFindBarVisible, openingSearch != nil,
               action == .nextMatch || action == .previousMatch {
                moveOpeningSearch(backwards: action == .previousMatch)
                return
            }
            if action == .showFindInterface, content == nil { pendingFind = true; return }
            container.finder.performAction(action)
        }

        private func revealOpeningSearch(in text: NSTextView) {
            guard pendingOpeningSearch else { return }
            pendingOpeningSearch = false
            guard let rule = openingRule, let match = highlightRanges.first(where: { $0.rule == rule }),
                  let index = navigationRanges.firstIndex(of: NSRange(location: match.start, length: match.length)) else { return }
            showHighlight(index, in: text)
        }

        private func moveOpeningSearch(backwards: Bool) {
            guard let text = textView, let rule = openingRule else { return }
            let matches = highlightRanges.filter { $0.rule == rule }
            let selected = firstSelectedRange
            let match = backwards
                ? matches.last(where: { $0.start < selected.location }) ?? matches.last
                : matches.first(where: { $0.start >= NSMaxRange(selected) }) ?? matches.first
            guard let match,
                  let index = navigationRanges.firstIndex(of: NSRange(location: match.start, length: match.length)) else { return }
            showHighlight(index, in: text)
        }

        var string: String { content ?? "" }
        var isSelectable: Bool { true }
        var isEditable: Bool { false }
        var allowsMultipleSelection: Bool { false }
        var firstSelectedRange: NSRange {
            guard let text = textView else { return NSRange(location: 0, length: 0) }
            let selection = text.selectedRange()
            if let finderSelection,
               NSIntersectionRange(finderSelection, NSRange(location: pageOffset, length: text.string.utf16.count)) == NSRange(location: pageOffset + selection.location, length: selection.length) {
                return finderSelection
            }
            return NSRange(location: pageOffset + selection.location, length: selection.length)
        }
        var selectedRanges: [NSValue] {
            get { [NSValue(range: firstSelectedRange)] }
            set {
                guard let range = newValue.first?.rangeValue, let text = textView else { return }
                revealPage(containing: range.location)
                let overlap = NSIntersectionRange(range, NSRange(location: pageOffset, length: text.string.utf16.count))
                guard overlap.length > 0 || range.length == 0 && range.location >= pageOffset && range.location <= pageOffset + text.string.utf16.count else { return }
                let local = range.length == 0 ? NSRange(location: range.location - pageOffset, length: 0)
                    : NSRange(location: overlap.location - pageOffset, length: overlap.length)
                text.setSelectedRange(local)
                finderSelection = range
            }
        }
        var visibleCharacterRanges: [NSValue] {
            guard let text = textView else { return [] }
            return [NSValue(range: NSRange(location: pageOffset, length: text.string.utf16.count))]
        }
        private func revealPage(containing location: Int) {
            guard let text = textView,
                  let page = pages.firstIndex(where: { NSLocationInRange(location, $0) }) else { return }
            if pageOffset != pages[page].location { showPage(page, in: text) }
        }
        func scrollRangeToVisible(_ range: NSRange) {
            guard let text = textView else { return }
            revealPage(containing: range.location)
            let overlap = NSIntersectionRange(range, NSRange(location: pageOffset, length: text.string.utf16.count))
            if overlap.length > 0 {
                let local = NSRange(location: overlap.location - pageOffset, length: overlap.length)
                text.setSelectedRange(local)
                finderSelection = range
                text.scrollRangeToVisible(local)
            }
        }
        func contentView(at index: Int, effectiveCharacterRange outRange: NSRangePointer) -> NSView {
            outRange.pointee = pages.first(where: { NSLocationInRange(index, $0) })
                ?? NSRange(location: pageOffset, length: textView?.string.utf16.count ?? 0)
            return textView ?? NSView()
        }
        func rects(forCharacterRange range: NSRange) -> [NSValue]? {
            guard let text = textView, let window = text.window else { return nil }
            let overlap = NSIntersectionRange(range, NSRange(location: pageOffset, length: text.string.utf16.count))
            guard overlap.length > 0 else { return [] }
            let rect = text.firstRect(forCharacterRange: NSRange(location: overlap.location - pageOffset, length: overlap.length), actualRange: nil)
            return [NSValue(rect: text.convert(window.convertFromScreen(rect), from: nil))]
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL, let location = SourceLocation(link: url) else { return false }
            openSource?(location)
            return true
        }

        private static func pageRanges(in content: String) -> [NSRange] {
            let limit = 65_536
            let original = content as NSString
            var lineLength = 0
            let hasLongLine = content.utf16.contains { unit in
                lineLength = unit == 10 || unit == 13 ? 0 : lineLength + 1
                return lineLength > limit
            }
            guard hasLongLine else { return [NSRange(location: 0, length: original.length)] }
            var pages: [NSRange] = []
            var start = 0
            while start < original.length {
                var end = min(original.length, start + limit)
                if end < original.length {
                    let newline = original.range(of: "\n", options: .backwards, range: NSRange(location: start, length: end - start))
                    if newline.location != NSNotFound { end = NSMaxRange(newline) }
                    else {
                        let boundary = original.rangeOfComposedCharacterSequence(at: end)
                        end = boundary.location > start ? boundary.location : NSMaxRange(boundary)
                    }
                }
                pages.append(NSRange(location: start, length: end - start))
                start = end
            }
            return pages
        }

        func showPage(_ page: Int, in text: NSTextView) {
            guard let content, !pages.isEmpty else { return }
            let page = min(pages.count - 1, max(0, page))
            let range = pages[page]
            pageOffset = range.location
            currentHighlight = nil
            navigationSelection = nil
            finderSelection = nil
            install((content as NSString).substring(with: range), in: text, replace: true)
            text.setSelectedRange(NSRange(location: 0, length: 0))
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
            container?.showPage(page, count: pages.count)
            container?.showHighlights(count: navigationRanges.count, current: nil)
        }

        private func jumpToInitialHighlight(in text: NSTextView) {
            guard let rule = initialHighlightRule,
                  let highlight = highlightRanges.first(where: { $0.rule == rule }),
                  let index = navigationRanges.firstIndex(of: NSRange(location: highlight.start, length: highlight.length)) else { return }
            showHighlight(index, in: text)
        }

        func jumpToHighlight(backwards: Bool, in text: NSTextView) {
            guard !navigationRanges.isEmpty else { return }
            let selected = text.selectedRange()
            let documentSelection = NSRange(location: pageOffset + selected.location, length: selected.length)
            let index: Int
            if let currentHighlight, navigationSelection == documentSelection {
                index = (currentHighlight + (backwards ? navigationRanges.count - 1 : 1)) % navigationRanges.count
            } else if backwards {
                index = navigationRanges.lastIndex(where: { $0.location < documentSelection.location }) ?? navigationRanges.count - 1
            } else {
                let start = NSMaxRange(documentSelection)
                index = navigationRanges.firstIndex(where: { $0.location >= start }) ?? 0
            }
            showHighlight(index, in: text)
        }

        private func showHighlight(_ index: Int, in text: NSTextView) {
            let match = navigationRanges[index]
            guard let page = pages.firstIndex(where: { NSLocationInRange(match.location, $0) }) else { return }
            if pageOffset != pages[page].location { showPage(page, in: text) }
            let visible = NSIntersectionRange(match, pages[page])
            let range = NSRange(location: visible.location - pageOffset, length: visible.length)
            let selection = (text.string as NSString).rangeOfComposedCharacterSequences(for: range)
            currentHighlight = index
            navigationSelection = NSRange(location: pageOffset + selection.location, length: selection.length)
            text.setSelectedRange(selection)
            text.scrollRangeToVisible(selection)
            text.showFindIndicator(for: selection)
            container?.showHighlights(count: navigationRanges.count, current: index)
        }

        private func install(_ content: String, in text: NSTextView, replace: Bool) {
            guard let storage = text.textStorage,
                  let manager = text.textLayoutManager?.textContentManager else { return }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 5
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: Palette.readingTextNS, .paragraphStyle: paragraph
            ]
            // TextKit 2 lays out visible paragraphs; colour them on demand rather
            // than building an attributed string for every line of a large payload.
            manager.performEditingTransaction {
                if replace { storage.setAttributedString(NSAttributedString(string: content, attributes: attributes)) }
                else { storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length)) }
                // Links are attached to visible paragraphs by the delegate below.
            }
        }

        func textContentStorage(_ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
            guard let storage = textContentStorage.textStorage,
                  range.length > 0, NSMaxRange(range) <= storage.length else { return nil }
            let original = storage.attributedSubstring(from: range)
            let documentRange = NSRange(location: pageOffset + range.location, length: range.length)
            let highlights = highlightRanges.compactMap { highlight -> TextHighlight? in
                let overlap = NSIntersectionRange(NSRange(location: highlight.start, length: highlight.length), documentRange)
                guard overlap.length > 0 else { return nil }
                return TextHighlight(start: overlap.location - documentRange.location, length: overlap.length, rule: highlight.rule)
            }
            let attributed = NSMutableAttributedString(attributedString: Syntax.attributed(
                original.string, highlights: highlights, rules: rules, fontSize: fontSize,
                textColour: Palette.readingTextNS, tokenRanges: annotationsReady ? tokenRanges : nil, offset: documentRange.location))
            if let paragraph = original.attribute(.paragraphStyle, at: 0, effectiveRange: nil) {
                attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attributed.length))
            }
            if annotationsReady {
                SourceReference.addLinks(to: attributed, references: sourceReferences, offset: documentRange.location)
            } else {
                SourceReference.addLinks(to: attributed, references: SourceReference.find(in: original.string))
            }
            if entrySeparators && original.string.hasPrefix("━━━━━━━━  Entry ") {
                attributed.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(10, fontSize - 1), weight: .medium),
                    .foregroundColor: Palette.mutedNS,
                    .backgroundColor: Palette.mutedNS.withAlphaComponent(0.08)
                ], range: NSRange(location: 0, length: attributed.length))
            }
            for overlap in Syntax.intersections(searchRanges, with: documentRange) {
                attributed.addAttributes([
                    .backgroundColor: Palette.highlightBackgrounds[0], .foregroundColor: Palette.highlights[0]
                ], range: overlap)
            }
            return NSTextParagraph(attributedString: attributed)
        }
    }
}
