import AppKit

final class LogTableContainer: NSView {
    let scroll = NSScrollView()
    let minimap = LogMinimap()
    private var minimapWidth: NSLayoutConstraint!

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        minimap.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        addSubview(minimap)
        minimap.scrollView = scroll
        minimapWidth = minimap.widthAnchor.constraint(equalToConstant: 112)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: minimap.leadingAnchor),
            minimap.trailingAnchor.constraint(equalTo: trailingAnchor),
            minimap.topAnchor.constraint(equalTo: topAnchor),
            minimap.bottomAnchor.constraint(equalTo: bottomAnchor), minimapWidth
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showMinimap(_ visible: Bool) {
        guard minimap.isHidden == visible else { return }
        minimap.isHidden = !visible
        minimapWidth.constant = visible ? 112 : 0
    }
}

// The preview and markers share the table's row geometry, including expanded
// entries. Source line counts never determine the scrollbar's position.
struct MinimapRows: Equatable {
    let count: Int
    let baseHeight: CGFloat
    let heights: [Int: CGFloat]
    private let changed: [Int]
    private let deltas: [CGFloat]

    init(count: Int, baseHeight: CGFloat, heights: [Int: CGFloat] = [:]) {
        let base = max(1, baseHeight)
        let kept = heights.filter { $0.key >= 0 && $0.key < count }
        let sorted = kept.keys.sorted()
        self.count = max(0, count)
        self.baseHeight = base
        self.heights = kept
        changed = sorted
        var total: CGFloat = 0
        deltas = sorted.map { total += kept[$0]! - base; return total }
    }

    var contentHeight: CGFloat { top(of: count) }

    func top(of row: Int) -> CGFloat {
        let row = min(count, max(0, row))
        var lower = 0, upper = changed.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if changed[middle] < row { lower = middle + 1 } else { upper = middle }
        }
        return CGFloat(row) * baseHeight + (lower > 0 ? deltas[lower - 1] : 0)
    }

    func height(of row: Int) -> CGFloat { heights[row] ?? baseHeight }

    func row(at y: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        var lower = 0, upper = count
        while lower < upper {
            let middle = (lower + upper) / 2
            if top(of: middle + 1) <= y { lower = middle + 1 } else { upper = middle }
        }
        return min(count - 1, lower)
    }
}

// A cached, bounded overview of the source file's displayed entries. Scrolling
// redraws only the viewport and selection overlays; it never reads or lays out
// the complete log. Actual miniature text is prepared once in the background.
final class LogMinimap: NSView {
    weak var scrollView: NSScrollView?
    var navigate: ((Double) -> Void)?
    var jumpToRow: ((Int) -> Void)?
    var beginNavigation: (() -> Void)?
    private(set) var rows = MinimapRows(count: 0, baseHeight: 60)
    private var results: LogResults?
    private var colours: [Int] = []
    private var samples: [MinimapSample] = []
    private var image: CGLayer?
    private var imageSize = NSSize.zero
    private var selection: Int?
    private var scrollTop: CGFloat = 0
    private var viewportHeight: CGFloat = 0
    private var scrollHeight: CGFloat = 0
    private var dragging = false
    private var dragStartY: CGFloat = 0
    private var dragStartProgress = 0.0
    private var dragTravel: CGFloat = 0
    private let worker = DispatchQueue(label: "app.lumen.minimap", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var serial = 0
    private var requestedID: ObjectIdentifier?
    private var requestedCount = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var overviewHeight: CGFloat { min(bounds.height, rows.contentHeight / rows.baseHeight * 3.5) }
    var canScroll: Bool { scrollHeight > viewportHeight + 0.5 }
    var scrollProgress: Double { canScroll ? Double(min(1, max(0, scrollTop / (scrollHeight - viewportHeight)))) : 0 }
    var sliderRect: NSRect {
        let height = min(overviewHeight, max(18, overviewHeight * viewportHeight / max(1, scrollHeight)))
        return NSRect(x: 1, y: CGFloat(scrollProgress) * max(0, overviewHeight - height),
                      width: max(0, bounds.width - 2), height: height)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Log minimap: miniature entry text with search and highlight markers. Click to jump; drag the shaded viewport to scroll. Click the coloured ruler to jump to a matching entry. Hide it using View → Show Minimap."
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Log minimap")
        setAccessibilityHelp("Click to jump or drag the viewport to scroll. Markers follow the displayed entries and current filters.")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { pending?.cancel() }

    func update(results: LogResults?, rules: [HighlightRule], selectedRow: Int?, baseHeight: CGFloat, heights: [Int: CGFloat]) {
        if self.results !== results {
            self.results = results
            samples = []
            serial += 1
            pending?.cancel()
            requestedID = nil
            image = nil
        }
        let nextRows = MinimapRows(count: results?.summary.visible ?? 0, baseHeight: baseHeight, heights: heights)
        let nextColours = rules.map(\.colour)
        if nextRows != rows || nextColours != colours { rows = nextRows; colours = nextColours; image = nil }
        selection = selectedRow
        requestSamples()
        needsDisplay = true
    }

    func updateViewport(top: CGFloat, height: CGFloat, extent: CGFloat) {
        guard scrollTop != top || viewportHeight != height || scrollHeight != extent else { return }
        scrollTop = top
        viewportHeight = height
        scrollHeight = extent
        setAccessibilityValue("\(Int(scrollProgress * 100))% through displayed entries")
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        image = nil
        requestSamples()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        image = nil
        needsDisplay = true
    }

    private func requestSamples() {
        guard !isHidden, bounds.width > 0, overviewHeight > 0, let results else { return }
        let count = min(1024, min(rows.count, max(2, Int(ceil(overviewHeight / 3.5)))))
        let id = ObjectIdentifier(results)
        guard requestedID != id || requestedCount != count else { return }
        requestedID = id; requestedCount = count
        serial += 1
        let request = serial
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            let samples = results.minimapSamples(count: count)
            DispatchQueue.main.async {
                guard let self, self.serial == request, self.results === results else { return }
                self.samples = samples
                self.image = nil
                self.needsDisplay = true
            }
        }
        pending = work
        worker.async(execute: work)
    }

    private func mapY(forRow row: Int, centre: Bool = false) -> CGFloat {
        let y = rows.top(of: row) + (centre ? rows.height(of: row) / 2 : 0)
        return y / max(1, rows.contentHeight) * overviewHeight
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        requestSamples()
        if image == nil || imageSize != bounds.size {
            imageSize = bounds.size
            // Give the cache the destination colour space so AppKit does not
            // alter highlight fills when compositing the miniature image.
            if let destination = NSGraphicsContext.current?.cgContext,
               let cached = CGLayer(destination, size: bounds.size, auxiliaryInfo: nil),
               let context = cached.context {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                drawOverview()
                NSGraphicsContext.restoreGraphicsState()
                image = cached
            }
        }
        if let image { NSGraphicsContext.current?.cgContext.draw(image, in: bounds) }
        guard rows.count > 0 else { return }
        let slider = NSBezierPath(roundedRect: sliderRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
        Palette.textNS.withAlphaComponent(dragging ? 0.7 : 0.4).setStroke()
        slider.lineWidth = 1
        slider.stroke()
        if let selection, selection >= 0, selection < rows.count {
            Palette.accentNS.setFill()
            NSRect(x: 2, y: mapY(forRow: selection), width: bounds.width - 4, height: 1).fill()
        }
    }

    private func drawOverview() {
        Palette.backgroundNS.setFill()
        bounds.fill()
        Palette.mutedNS.withAlphaComponent(0.16).setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        guard let bins = results?.summary.minimap, !bins.isEmpty else { return }
        let textWidth = max(1, bounds.width - 25)
        let searchColour = Palette.highlights[0]
        let searchBackground = Palette.highlightBackgrounds[0]
        // Merge bins to screen rows so drawing cost stays bounded. Unlike text
        // samples, marker buckets include every matching displayed entry.
        for (index, bin) in bins.enumerated() where bin.search || bin.highlights != 0 {
            let first = (index * rows.count + bins.count - 1) / bins.count
            let end = min(rows.count, ((index + 1) * rows.count + bins.count - 1) / bins.count)
            let top = mapY(forRow: first)
            let bottom = mapY(forRow: max(first + 1, end))
            let height = max(2, bottom - top)
            let matchingColours = (0..<Palette.highlights.count).filter { bin.highlights & (1 << $0) != 0 }
            if bin.search && matchingColours.isEmpty {
                searchBackground.setFill()
                NSRect(x: 3, y: top, width: textWidth, height: height).fill()
            }
            if bin.search {
                searchColour.setFill()
                NSRect(x: bounds.width - 5, y: top, width: 4, height: height).fill()
            }
            for (offset, colour) in matchingColours.enumerated() {
                // Keep the same soft fill as the log. Adjacent colours remain
                // separate instead of blending into a different colour.
                let width = textWidth / CGFloat(matchingColours.count)
                Palette.highlightBackgrounds[colour].setFill()
                NSRect(x: 3 + CGFloat(offset) * width, y: top, width: width, height: height).fill()
                Palette.highlights[colour].setFill()
                NSRect(x: bounds.width - 21 + CGFloat(colour) * 2.5, y: top, width: 2, height: height).fill()
            }
        }
        let font = NSFont.monospacedSystemFont(ofSize: 2.2, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        for sample in samples where sample.row < rows.count {
            let y = mapY(forRow: sample.row)
            let text = String(sample.text.prefix(160))
            let ink = sample.level == "ERROR" || ["FATAL", "CRITICAL", "ALERT", "EMERGENCY"].contains(sample.level)
                ? Palette.native(light: 0xA3322D, dark: 0xE4A39D) : Palette.textNS.withAlphaComponent(0.65)
            let attributed = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph])
            for match in sample.search { colourMatch(attributed, start: match.start, length: match.length, colour: searchColour, background: searchBackground) }
            for match in sample.highlights where colours.indices.contains(match.rule) {
                let colour = colours[match.rule] % Palette.highlights.count
                colourMatch(attributed, start: match.start, length: match.length,
                            colour: Palette.highlights[colour], background: Palette.highlightBackgrounds[colour])
            }
            attributed.draw(in: NSRect(x: 4, y: y, width: textWidth, height: 3.5))
            if rows.height(of: sample.row) > rows.baseHeight + 1 {
                let end = mapY(forRow: sample.row + 1)
                for (offset, line) in sample.preview.split(separator: "\n").prefix(8).enumerated() where y + CGFloat(offset + 2) * 3.5 <= end {
                    (String(line.prefix(160)) as NSString).draw(in: NSRect(x: 7, y: y + CGFloat(offset + 1) * 3.5, width: textWidth - 3, height: 3.5),
                        withAttributes: [.font: font, .foregroundColor: Palette.mutedNS, .paragraphStyle: paragraph])
                }
            }
        }
    }

    private func colourMatch(_ text: NSMutableAttributedString, start: Int, length: Int, colour: NSColor, background: NSColor) {
        guard start >= 0, start < text.length, length > 0 else { return }
        let range = NSRange(location: start, length: min(length, text.length - start))
        text.addAttributes([.foregroundColor: colour, .backgroundColor: background], range: range)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseDown(with event: NSEvent) {
        guard rows.count > 0, overviewHeight > 0 else { return }
        window?.makeFirstResponder(self)
        beginNavigation?()
        let point = convert(event.locationInWindow, from: nil)
        if !sliderRect.contains(point) {
            var row = rows.row(at: min(1, max(0, point.y / overviewHeight)) * rows.contentHeight)
            if point.x >= bounds.width - 22, let matches = results?.summary.matches, !matches.isEmpty {
                var lower = 0, upper = matches.count
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if matches[middle] < row { lower = middle + 1 } else { upper = middle }
                }
                let before = matches[max(0, lower - 1)], after = matches[min(matches.count - 1, lower)]
                row = abs(before - row) <= abs(after - row) ? before : after
            }
            jumpToRow?(row)
        }
        // Grab the current scroll position without jumping on mouse-down. Drag
        // distance uses the slider's travel, so both ends remain reachable.
        dragStartY = point.y
        dragStartProgress = scrollProgress
        dragTravel = max(0, overviewHeight - sliderRect.height)
        dragging = canScroll && dragTravel > 0
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, dragTravel > 0 else { return }
        let delta = convert(event.locationInWindow, from: nil).y - dragStartY
        navigate?(min(1, max(0, dragStartProgress + Double(delta / dragTravel))))
    }

    override func mouseUp(with event: NSEvent) { dragging = false; needsDisplay = true }
    override func scrollWheel(with event: NSEvent) { scrollView?.scrollWheel(with: event) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126: step(-rows.baseHeight)
        case 125: step(rows.baseHeight)
        case 116: step(-viewportHeight * 0.9)
        case 121: step(viewportHeight * 0.9)
        case 115: beginNavigation?(); navigate?(0)
        case 119: beginNavigation?(); navigate?(1)
        default: super.keyDown(with: event)
        }
    }

    private func step(_ amount: CGFloat) {
        guard canScroll else { return }
        beginNavigation?()
        navigate?(min(1, max(0, scrollProgress + Double(amount / (scrollHeight - viewportHeight)))))
    }

    override func accessibilityPerformIncrement() -> Bool { step(viewportHeight * 0.9); return true }
    override func accessibilityPerformDecrement() -> Bool { step(-viewportHeight * 0.9); return true }
}
