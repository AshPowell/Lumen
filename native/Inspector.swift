import AppKit
import SwiftUI

private typealias InspectorState<Value> = SwiftUI.State<Value>

final class EntryInspection: ObservableObject {
    struct Key: Hashable {
        let documentID: UUID
        let contentID: UUID
        let entryID: Int
    }

    let key: Key
    let url: URL
    @Published var row: LogRow
    @Published var results: LogResults
    @Published var findRequest: UUID?
    @Published var openingSearch: EntrySearch?

    init(key: Key, url: URL, row: LogRow, results: LogResults) {
        self.key = key
        self.url = url
        self.row = row
        self.results = results
        openingSearch = results.openingSearch()
    }
}

final class EntryInspectorWindowController: NSWindowController, NSWindowDelegate {
    let inspection: EntryInspection
    private let workspace: Workspace
    var onClose: (() -> Void)?

    init(workspace: Workspace, inspection: EntryInspection) {
        self.workspace = workspace
        self.inspection = inspection
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "\(inspection.url.lastPathComponent) · Line \(inspection.row.line)"
        window.representedURL = inspection.url
        window.contentMinSize = NSSize(width: 800, height: 500)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.backgroundColor = .windowBackgroundColor
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.contentView = NSHostingView(rootView: EntryInspectorWindow(workspace: workspace, inspection: inspection))
        super.init(window: window)
        window.delegate = self
        window.center()
        windowFrameAutosaveName = "EntryInspector"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func copyEntry() {
        if inspection.row.time_group, let position = inspection.results.position(forEntryID: inspection.row.id) {
            workspace.copyEntries(results: inspection.results, positions: IndexSet(integer: position))
        } else { workspace.copyEntry(inspection.row) }
    }
    func toggleBookmark() {
        workspace.toggleBookmark(inspection.row.id, documentID: inspection.key.documentID, contentID: inspection.key.contentID)
    }
    func find() { inspection.findRequest = UUID() }
    func findNext(backwards: Bool = false) {
        guard let window, DetailText.performFind(backwards ? .previousMatch : .nextMatch, in: window) else { find(); return }
    }
    func windowWillClose(_ notification: Notification) {
        onClose?()
        onClose = nil
    }
}

private struct EntryInspectorWindow: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var inspection: EntryInspection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text").foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(inspection.url.lastPathComponent).font(.system(size: 13, weight: .semibold))
                    Text(inspection.url.deletingLastPathComponent().path).font(.system(size: 10)).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.head).textSelection(.enabled)
                }
                Spacer()
                IconButton(symbol: "textformat.size.smaller", help: "Make log and inspector text smaller. Current size: \(Int(workspace.fontSize)) points.") { workspace.fontSize = max(11, workspace.fontSize - 1) }
                IconButton(symbol: "textformat.size.larger", help: "Make log and inspector text larger. Current size: \(Int(workspace.fontSize)) points.") { workspace.fontSize = min(19, workspace.fontSize + 1) }
            }.padding(.horizontal, 20).padding(.vertical, 14).background(.bar)
            if inspection.row.time_group {
                TimeGroupDetail(workspace: workspace, row: inspection.row, results: inspection.results, url: inspection.url, inspection: inspection, windowFindRequest: inspection.findRequest, openingSearch: inspection.openingSearch)
            } else {
                EntryDetail(workspace: workspace, row: inspection.row, inspection: inspection, windowFindRequest: inspection.findRequest, openingSearch: inspection.openingSearch)
            }
            HStack {
                Text("This entry stays open while you browse the log.")
                Spacer()
                Text("⌘W to close")
            }.font(.system(size: 10)).foregroundStyle(Palette.muted).padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.readingBackground).foregroundStyle(Palette.text).tint(Palette.accent)
            .preferredColorScheme(workspace.appearance.colourScheme)
            .overlay(alignment: .bottom) {
                if let toast = workspace.toast {
                    Text(toast).font(.system(size: 12)).padding(.horizontal, 18).padding(.vertical, 12)
                        .glassEffect().padding(.bottom, 35)
                }
            }
    }
}

struct Inspector: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        Group {
            if let row = workspace.selectedRow {
                if row.time_group, let results = workspace.results {
                    TimeGroupDetail(workspace: workspace, row: row, results: results, url: workspace.active?.url, position: workspace.selectedPosition)
                        .id("\(workspace.activeID?.uuidString ?? "")-\(row.id)")
                } else {
                    EntryDetail(workspace: workspace, row: row).id("\(workspace.activeID?.uuidString ?? "")-\(row.id)-\(workspace.highlightRevealID)")
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "text.magnifyingglass").font(.system(size: 25)).foregroundStyle(Palette.muted)
                    Text("Select an entry to read the full error.").font(.system(size: 14, weight: .medium))
                    Text("Messages, exception chains, context and original text appear here.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.tint(Palette.accent).background(Palette.readingBackground).overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
    }
}

private struct TimeGroupDetail: View {
    @ObservedObject var workspace: Workspace
    let row: LogRow
    let results: LogResults
    let url: URL?
    var position: Int? = nil
    var inspection: EntryInspection? = nil
    var windowFindRequest: UUID? = nil
    var openingSearch: EntrySearch? = nil
    @InspectorState private var page: TimeGroupPage?
    @InspectorState private var start = 0
    @InspectorState private var previous: [Int] = []
    @InspectorState private var pretty = true
    @InspectorState private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label("\(Format.count(row.group_count)) entries", systemImage: "rectangle.stack")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(row.day) · \(row.time)").font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                IconButton(symbol: "magnifyingglass", help: "Search this group and highlight matching text (⌘F).", label: "Find in entries") { requestFind() }
                if let position {
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Open all entries at this timestamp in a separate window.", label: "Open in window") {
                        workspace.openEntryWindow(position)
                    }
                }
                IconButton(symbol: "doc.on.doc", help: "Copy every entry in this time group in its original form, without the reading separators.", label: "Copy all entries") {
                    if let position = results.position(forEntryID: row.id) {
                        workspace.copyEntries(results: results, positions: IndexSet(integer: position))
                    }
                }
            }.padding(.horizontal, 20).frame(height: 47)
            HStack {
                if let page {
                    Text(page.start == 0 && page.next == nil ? "All entries · in file order · ms from first entry" : "Entries \(Format.count(page.start + 1))–\(Format.count(page.end)) of \(Format.count(page.total)) · ms from first entry")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    if !previous.isEmpty || page.next != nil {
                        Button("Previous entries") {
                            if let value = previous.popLast() { start = value }
                        }.disabled(previous.isEmpty)
                        Button("Next entries") {
                            if let next = page.next { previous.append(start); start = next }
                        }.disabled(page.next == nil)
                    }
                }
                Spacer()
                Toggle("Format JSON / XML", isOn: $pretty).toggleStyle(.checkbox).font(.system(size: 11))
            }.padding(.horizontal, 20).padding(.bottom, 10)
            Divider()
            if let error {
                Text(error).foregroundStyle(Palette.level("ERROR")).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let page {
                DetailText(row: row, rules: workspace.rules, pretty: pretty, contentOverride: page.text,
                           fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue,
                           entrySeparators: true,
                           findRequest: inspection == nil ? workspace.entryFindRequest : windowFindRequest,
                           openingSearch: openingSearch, showRawForSearch: { pretty = false },
                           openSource: { workspace.openSource($0, relativeTo: url) })
                    .id("\(row.id)-\(start)")
            } else {
                ProgressView("Loading entries…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.foregroundStyle(Palette.readingText).background(Palette.readingBackground)
            .task(id: "\(ObjectIdentifier(results))-\(start)") {
                if page?.start != start { page = nil }
                error = nil
                let id = row.id
                let offset = start < row.group_count ? start : 0
                if offset != start { start = offset; previous.removeAll() }
                let loaded = await Task.detached(priority: .userInitiated) {
                    Result { try results.timeGroupPage(id: id, start: offset) }
                }.value
                guard !Task.isCancelled else { return }
                switch loaded {
                case .success(let value): page = value
                case .failure(let failure): error = failure.localizedDescription
                }
            }
    }

    private func requestFind() {
        if let inspection { inspection.findRequest = UUID() }
        else { workspace.entryFindRequest = UUID() }
    }
}

private struct EntryDetail: View {
    @ObservedObject var workspace: Workspace
    let row: LogRow
    var inspection: EntryInspection? = nil
    var windowFindRequest: UUID? = nil
    var openingSearch: EntrySearch? = nil
    @InspectorState private var tab = "Overview"
    @InspectorState private var chain = 0
    @InspectorState private var applicationOnly = true
    @InspectorState private var pretty = true
    @InspectorState private var messageOnly = true
    @InspectorState private var entryContent: MessageContent?
    @InspectorState private var decodedContent: MessageContent?
    @InspectorState private var highlightRule: Int?

    init(workspace: Workspace, row: LogRow, inspection: EntryInspection? = nil, windowFindRequest: UUID? = nil, openingSearch: EntrySearch? = nil) {
        self.workspace = workspace
        self.row = row
        self.inspection = inspection
        self.windowFindRequest = windowFindRequest
        self.openingSearch = openingSearch
        let initial = row.preferredExceptionIndex
        _tab = InspectorState(initialValue: openingSearch != nil || row.bytes > 262_144 && row.exceptions.isEmpty && row.match_previews.isEmpty ? "Message" : "Overview")
        _messageOnly = InspectorState(initialValue: openingSearch == nil)
        _chain = InspectorState(initialValue: initial)
        _applicationOnly = InspectorState(initialValue: row.exceptions.indices.contains(initial) && row.exceptions[initial].hasProjectFrames)
        let cached = MessageContent.cached(row.raw)
        _entryContent = InspectorState(initialValue: cached)
        _decodedContent = InspectorState(initialValue: (row.message_body ?? cached?.decodedMessage).flatMap { MessageContent.cached($0) })
    }

    private var content: MessageContent? {
        if messageOnly, let decodedContent { return decodedContent }
        return entryContent
    }
    private var findRequest: UUID? { inspection == nil ? workspace.entryFindRequest : windowFindRequest }
    private func requestFind() {
        if let inspection { inspection.findRequest = UUID() }
        else { workspace.entryFindRequest = UUID() }
    }

    private var messagePreview: String { MessageContent.read(String(row.message.prefix(4096))).readableText }

    private var exception: LogException? { row.exceptions.indices.contains(chain) ? row.exceptions[chain] : nil }
    private var sourceDocument: LogDocument? {
        guard let inspection else { return workspace.active }
        return workspace.documents.first { $0.id == inspection.key.documentID && $0.contentID == inspection.key.contentID }
    }
    private var bookmarked: Bool { sourceDocument?.bookmarks.contains(row.id) == true }
    private var applicationFrames: [LogFrame] { exception?.frames.filter(\.application) ?? [] }
    private var shownFrames: [LogFrame] {
        applicationOnly && !applicationFrames.isEmpty ? applicationFrames : exception?.frames ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(row.level).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Palette.level(row.level))
                Text(row.timestamp.map { Format.date.string(from: Date(milliseconds: $0)) } ?? "No timestamp")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                Text("Lines \(row.line)–\(row.line + row.lines - 1)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                if let channel = row.channel { Text(channel).font(.system(size: 11)).foregroundStyle(Palette.muted) }
                Spacer(minLength: 0)
                IconButton(symbol: "magnifyingglass", help: "Search the current text view and highlight matching text (⌘F). From Overview or Stack trace, opens the complete Message view.", label: "Find in entry") { requestFind() }
                if inspection == nil, let position = workspace.selectedPosition {
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Open this entry in a separate, resizable inspector window. Double-clicking a log entry does the same (⌥⌘↩).", label: "Open in window") { workspace.openEntryWindow(position) }
                }
                IconButton(symbol: bookmarked ? "bookmark.fill" : "bookmark", help: sourceDocument == nil ? "The source log has been closed or replaced. This entry remains available to read and copy." : bookmarked ? "Remove this entry from bookmarks (⌘B)." : "Bookmark this entry for later (⌘B).") {
                    workspace.toggleBookmark(row.id, documentID: inspection?.key.documentID, contentID: inspection?.key.contentID)
                }.disabled(sourceDocument == nil)
                IconButton(symbol: "doc.on.doc", help: "Copy this entry’s original log text, including its context and stack trace (⇧⌘C).") { workspace.copyEntry(row) }
            }.padding(.horizontal, 20).frame(height: 47)
            HStack {
                Picker("Entry view", selection: $tab) {
                    Text("Overview").tag("Overview")
                    Text("Message").tag("Message")
                    Text("Stack trace").tag("Stack trace")
                    Text("Context").tag("Context")
                    Text("Raw").tag("Raw")
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 470)
                    .help("Message automatically formats JSON and XML among ordinary text. Overview shows the error and matching excerpts. Stack trace shows linked exceptions. Context shows structured data. Raw always shows the original text.")
                Spacer(minLength: 0)
            }.padding(.horizontal, 20).padding(.bottom, 10)
            Rectangle().fill(Palette.border).frame(height: 1)
            switch tab {
            case "Stack trace": stackTrace
            case "Message":
                VStack(spacing: 0) {
                    HStack {
                        Text(content.map { $0.payloads.isEmpty ? "Message text" : "\($0.languages) detected · \($0.payloads.count) \($0.payloads.count == 1 ? "block" : "blocks")" } ?? "Preparing message…")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                        if decodedContent != nil {
                            Picker("Content", selection: $messageOnly) {
                                Text(row.message_body == nil ? "Message field" : "Message").tag(true)
                                Text("Whole entry").tag(false)
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                                .help("Read just the message, or format the complete entry including its metadata and context.")
                        }
                        Spacer()
                        Toggle("Format JSON / XML", isOn: $pretty).toggleStyle(.checkbox).font(.system(size: 11))
                            .help("Indent recognised JSON and XML blocks, keeping the surrounding text. Turn off to see the message with its original spacing. Copy Entry and Raw always use the original log text.")
                    }.padding(.horizontal, 20).padding(.top, 11)
                    if let content {
                        DetailText(row: row, rules: workspace.rules, pretty: pretty, contentOverride: content.source, fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue, initialHighlightRule: highlightRule, findRequest: findRequest, preparedContent: content, openingSearch: openingSearch, showRawForSearch: { tab = "Raw" }, openSource: openSource)
                    } else {
                        ProgressView("Preparing message…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            case "Context":
                DetailText(row: row, rules: workspace.rules, pretty: false, contentOverride: row.context_json ?? "No structured context was found in this entry.", fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue, findRequest: findRequest, openingSearch: openingSearch, openSource: openSource)
            case "Raw":
                VStack(spacing: 0) {
                    HStack {
                        Text("Original log entry · \(Format.bytes(row.bytes))").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Spacer()
                        Text("Original text").font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }.padding(.horizontal, 20).padding(.top, 11)
                    DetailText(row: row, rules: workspace.rules, pretty: false, fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue, findRequest: findRequest, openingSearch: openingSearch, openSource: openSource)
                }
            default: overview
            }
            if row.truncated {
                Text("The raw view shows the first 16 MiB. Highlight excerpts can include matches beyond that limit.")
                    .font(.system(size: 11)).foregroundStyle(Palette.level("WARN")).padding(12)
            }
        }.foregroundStyle(Palette.readingText).background(Palette.readingBackground)
            .onChange(of: openingSearch?.id) { _, id in
                if id != nil { messageOnly = false; tab = "Message"; highlightRule = nil }
            }
            .onChange(of: findRequest) { _, request in
                if request != nil, tab == "Overview" || tab == "Stack trace" {
                    messageOnly = false
                    tab = "Message"
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                guard let location = SourceLocation(link: url) else { return .systemAction }
                openSource(location)
                return .handled
            })
            .task(id: row.raw) {
                let raw = row.raw
                let message = row.message_body
                if let message {
                    let decoded = await Task.detached(priority: .userInitiated) { MessageContent.read(message) }.value
                    guard !Task.isCancelled else { return }
                    decodedContent = decoded
                }
                let prepared = await Task.detached(priority: .userInitiated) {
                    let entry = MessageContent.read(raw)
                    let decoded = (message ?? entry.decodedMessage).map { MessageContent.read($0) }
                    return (entry, decoded)
                }.value
                guard !Task.isCancelled else { return }
                entryContent = prepared.0
                decodedContent = prepared.1
            }
    }

    private func openSource(_ location: SourceLocation) {
        workspace.openSource(location, relativeTo: inspection?.url ?? workspace.active?.url)
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if !row.match_previews.isEmpty {
                    Text("HIGHLIGHT MATCHES").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Palette.muted)
                    ForEach(row.match_previews) { preview in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Line \(preview.line)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                            Text(workspace.linkedText(preview.text))
                                .font(.system(size: workspace.fontSize, design: .monospaced)).lineSpacing(4).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Jump to highlight") {
                                highlightRule = preview.rule
                                pretty = true
                                messageOnly = false
                                tab = "Message"
                            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                                .help("Show this term in the complete formatted message.")
                        }.padding(10).background(Palette.readingPanel).clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    Text("Matching excerpts from the complete entry, including collapsed text.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Divider().padding(.vertical, 2)
                }
                Text(workspace.linkedText(messagePreview)).font(.system(size: workspace.fontSize + 2, weight: .medium)).lineSpacing(5)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                if row.message.prefix(4097).count > 4096 {
                    Button("Read the complete message") { tab = "Message" }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.accent)
                }
                if let content, !content.payloads.isEmpty {
                    HStack {
                        Label("\(content.languages) detected", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button("View formatted message") { pretty = true; tab = "Message" }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                            .help("Read all JSON and XML blocks with their surrounding message text and your highlight colours.")
                    }
                    ForEach(row.exceptions.isEmpty ? Array(content.payloads.prefix(2)) : []) { payload in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(payload.kind.rawValue).font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Palette.muted)
                            Text(syntaxText(payload.preview)).font(.system(size: workspace.fontSize - 1, design: .monospaced))
                                .lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            if payload.preview != payload.formatted {
                                Button("Read complete block") { pretty = true; tab = "Message" }
                                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                            }
                        }.padding(12).background(Palette.readingPanel).clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    if content.payloads.count > 2 {
                        Button("Show all \(content.payloads.count) blocks") { pretty = true; tab = "Message" }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                    }
                }
                if let first = row.preferredException {
                    Text(workspace.highlightedText(first.class_name)).font(.system(size: workspace.fontSize - 1, design: .monospaced))
                        .foregroundStyle(Palette.level(row.level)).textSelection(.enabled)
                    if let location = first.location {
                        Label { Text(workspace.linkedText(location)) } icon: { Image(systemName: "doc.text") }.font(.system(size: workspace.fontSize - 1, design: .monospaced))
                            .foregroundStyle(Palette.readingText).textSelection(.enabled)
                    }
                    if row.exceptions.count > 1 {
                        Button {
                            chain = row.exceptions.count - 1; tab = "Stack trace"
                        } label: {
                            Label("Caused by \(row.exceptions.last?.shortName ?? "another exception") · \(row.exceptions.count) linked exceptions", systemImage: "arrow.turn.down.right")
                                .font(.system(size: 12, weight: .medium))
                        }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                    }
                    let appFrames = first.hasProjectFrames ? first.frames.filter(\.application) : []
                    HStack {
                        Text(appFrames.isEmpty ? "STACK TRACE" : "APPLICATION FRAMES").font(.system(size: 9, weight: .semibold)).tracking(1)
                        Spacer()
                        Button("Show all \(first.frames.count) frames") { chain = row.preferredExceptionIndex; applicationOnly = false; tab = "Stack trace" }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                    }.foregroundStyle(Palette.muted).padding(.top, 5)
                    ForEach(Array((appFrames.isEmpty ? first.frames : appFrames).prefix(4))) { frame in
                        StackFrameView(frame: frame, workspace: workspace)
                    }
                } else if !row.preview.isEmpty {
                    Text(workspace.linkedText(String(row.preview.prefix(4096)))).font(.system(size: workspace.fontSize, design: .monospaced)).lineSpacing(5).textSelection(.enabled)
                    Button("Read the complete entry") { tab = "Raw" }.buttonStyle(.plain).foregroundStyle(Palette.accent).font(.system(size: 12))
                }
                if let context = row.context_json, context != "{}" {
                    Button { tab = "Context" } label: { Label("View structured context", systemImage: "curlybraces") }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.accent)
                }
            }.padding(21)
        }
    }

    private func syntaxText(_ text: String) -> AttributedString {
        let attributed = NSMutableAttributedString(attributedString: Syntax.attributed(text, highlights: workspace.textHighlighter.highlights(in: text), rules: workspace.rules, fontSize: workspace.fontSize - 1, textColour: Palette.readingTextNS))
        SourceReference.addLinks(to: attributed, references: SourceReference.find(in: text))
        return AttributedString(attributed)
    }

    private var stackTrace: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 15) {
                if row.exceptions.count > 1 {
                    Picker("Exception", selection: $chain) {
                        ForEach(row.exceptions.indices, id: \.self) { index in
                            Text("\(index == 0 ? "Logged error" : "Caused by \(index)"): \(row.exceptions[index].shortName)").tag(index)
                        }
                    }.frame(maxWidth: 430)
                        .help("Choose the logged error or one of its causes. Each exception has its own stack frames. Lumen initially shows the first useful trace with source locations.")
                } else {
                        Text(workspace.highlightedText(exception?.class_name ?? "No structured stack trace found")).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
                Spacer()
                if !applicationFrames.isEmpty {
                    Toggle("Application frames only", isOn: $applicationOnly).toggleStyle(.checkbox).font(.system(size: 11))
                        .help("Show frames from your application and entry points. Turn this off to include vendor and framework frames as well.")
                }
                Text("\(shownFrames.count) frames").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    if let exception {
                        Text(workspace.linkedText(MessageContent.read(exception.message).readableText)).font(.system(size: workspace.fontSize, weight: .medium)).lineSpacing(4).textSelection(.enabled).padding(.bottom, 7)
                        if let location = exception.location {
                            Text(workspace.linkedText(location)).font(.system(size: workspace.fontSize - 1, design: .monospaced)).textSelection(.enabled).padding(.bottom, 7)
                        }
                    }
                    ForEach(shownFrames) { frame in StackFrameView(frame: frame, workspace: workspace) }
                    if exception == nil {
                        Text("Open Raw to read the complete entry.").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        Button("Open Raw") { tab = "Raw" }.buttonStyle(.bordered)
                    }
                }.padding(.horizontal, 20).padding(.bottom, 20)
            }
        }
    }
}

private struct StackFrameView: View {
    let frame: LogFrame
    @ObservedObject var workspace: Workspace
    private var fontSize: Double { workspace.fontSize }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("#\(frame.number)").font(.system(size: fontSize - 1, design: .monospaced)).foregroundStyle(Palette.muted).frame(width: 34, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                if let line = frame.line, !frame.file.isEmpty {
                    let location = SourceLocation(path: frame.file, line: line)
                    Link(destination: location.link) {
                        Text(workspace.highlightedText(frame.shortFile + ":\(line)"))
                            .underline().font(.system(size: fontSize, weight: .medium, design: .monospaced))
                    }.foregroundStyle(Palette.accent).help("Open \(frame.file):\(line) in VS Code")
                } else {
                    Text(workspace.highlightedText(frame.shortFile))
                        .font(.system(size: fontSize, weight: .medium, design: .monospaced)).foregroundStyle(frame.application ? Palette.accent : Palette.readingText)
                }
                Text(workspace.highlightedText(frame.call)).font(.system(size: fontSize - 1, design: .monospaced)).foregroundStyle(Palette.readingText).lineSpacing(3)
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(12).background(frame.application ? Palette.accent.opacity(0.04) : Palette.readingPanel)
            .clipShape(RoundedRectangle(cornerRadius: 6)).help(frame.file)
    }
}
