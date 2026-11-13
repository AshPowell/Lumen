import AppKit
import SwiftUI
import Darwin

enum Palette {
    static func native(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }
    static let backgroundNS = native(light: 0xFCFDFC, dark: 0x111617)
    static let sidebarNS = native(light: 0xF0F3F0, dark: 0x171D1E)
    static let panelNS = native(light: 0xE6ECE7, dark: 0x1C2324)
    static let textNS = native(light: 0x1C2923, dark: 0xE6ECE8)
    static let mutedNS = native(light: 0x5B6C62, dark: 0x9EADA5)
    static let selectionNS = native(light: 0xDDEDE1, dark: 0x25382F)
    static let readingBackgroundNS = NSColor.textBackgroundColor
    static let readingTextNS = NSColor.textColor
    static let background = Color(nsColor: backgroundNS)
    static let sidebar = Color(nsColor: sidebarNS)
    static let panel = Color(nsColor: panelNS)
    static let border = Color(nsColor: native(light: 0x000000, dark: 0xFFFFFF)).opacity(0.09)
    static let shade = Color(nsColor: native(light: 0x000000, dark: 0xFFFFFF))
    static let accentNS = native(light: 0x276C46, dark: 0xB8E3C2)
    static let accent = Color(nsColor: accentNS)
    static let text = Color(nsColor: textNS)
    static let muted = Color(nsColor: mutedNS)
    static let readingBackground = Color(nsColor: readingBackgroundNS)
    static let readingText = Color(nsColor: readingTextNS)
    static let readingPanel = Color(nsColor: native(light: 0xF6F8F7, dark: 0x282E2A))
    static let highlights: [NSColor] = zip([0x5C4300, 0x204F80, 0x71305F, 0x245837, 0x7D3528, 0x51407D],
                                          [0xFFE9A6, 0xD3E8FF, 0xF7D9F1, 0xD8F5DF, 0xFFDCCF, 0xE4DCFF])
        .map { native(light: $0.0, dark: $0.1) }
    static let highlightBackgrounds: [NSColor] = zip([0xFFF3CC, 0xE7F1FF, 0xF5EAF7, 0xE8F5EB, 0xFDECE6, 0xEFEDFC],
                                                   [0x554A33, 0x334B63, 0x54405A, 0x395343, 0x5C4239, 0x4A4262])
        .map { native(light: $0.0, dark: $0.1) }

    static func level(_ value: String) -> Color {
        switch value {
        case "FATAL", "CRITICAL", "ALERT", "EMERGENCY", "ERROR": return Color(nsColor: native(light: 0xB52C25, dark: 0xF0A39C))
        case "WARN", "WARNING": return Color(nsColor: native(light: 0x856000, dark: 0xE6CC90))
        case "INFO", "NOTICE": return Color(nsColor: native(light: 0x286C49, dark: 0xACD8BF))
        case "DEBUG", "TRACE": return Color(nsColor: native(light: 0x4E6190, dark: 0xADBDE0))
        default: return muted
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var colourScheme: ColorScheme? { self == .system ? nil : (self == .light ? .light : .dark) }
}

extension Color {
    init(hex: Int) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

struct HighlightRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var regex = false
    var caseSensitive = false
    var enabled = true
    var colour = 0

    var config: [String: Any] {
        ["text": text, "regex": regex, "case_sensitive": caseSensitive, "enabled": enabled, "colour": colour]
    }
}

struct HistogramBin: Decodable {
    let count: Int
    let errors: Int
}

struct MinimapBin: Decodable {
    let search: Bool
    let highlights: Int
}

struct MinimapMatch: Decodable {
    let start: Int
    let length: Int
}

struct MinimapSample: Decodable {
    let row: Int
    let text: String
    let level: String
    let preview: String
    let highlights: [TextHighlight]
    let search: [MinimapMatch]
}

struct LogSummary: Decodable {
    let path: String
    let bytes: UInt64
    let source_bytes: UInt64
    let gzip: Bool
    let total: Int
    let lines: UInt64
    let visible: Int
    let filtered: Int
    let groups: Int
    let collapsed_groups: Int
    let latest_position: Int?
    let matches: [Int]
    let rule_counts: [Int]
    let levels: [Int]
    let from: Int64?
    let to: Int64?
    let bins: [HistogramBin]
    let index_ms: Int
    let query_ms: Int
    let reset_bookmarks: Bool
    let format: String
    let encoding: String
    let minimap: [MinimapBin]

    func timelineInterval(for index: Int) -> DateInterval? {
        guard bins.indices.contains(index), let from, let to, to >= from else { return nil }
        let width = Double(to - from) / Double(bins.count)
        let start = from + Int64(Double(index) * width)
        let end = index == bins.count - 1 ? to : from + Int64(Double(index + 1) * width)
        return DateInterval(start: Date(milliseconds: start), end: Date(milliseconds: end))
    }

    func isTimelineBinSelected(_ index: Int, selection: DateInterval?) -> Bool {
        guard let selection, let interval = timelineInterval(for: index) else { return false }
        if selection.duration == 0 {
            guard let from, let to, selection.start >= Date(milliseconds: from), selection.start <= Date(milliseconds: to) else { return false }
            let bin = to == from ? 0 : min(bins.count - 1, max(0, Int(Double(selection.start.milliseconds - from) / Double(to - from) * Double(bins.count))))
            return index == bin
        }
        return (interval.intersection(with: selection)?.duration ?? 0) > 0
    }
}

struct TextHighlight: Decodable, Equatable {
    let start: Int
    let length: Int
    let rule: Int
}

struct HighlightPreview: Decodable, Identifiable {
    let rule: Int
    let line: UInt64
    let start: Int
    let text: String
    let highlights: [TextHighlight]
    var id: String { "\(rule):\(line):\(start)" }
}

struct LogRow: Decodable, Identifiable {
    let id: Int
    let group_id: Int
    let group_count: Int
    let group_expanded: Bool
    let group_ordinal: Int
    let time_group: Bool
    var isGroupChild: Bool { group_expanded && group_ordinal > 1 }
    let line: UInt64
    let lines: UInt64
    let timestamp: Int64?
    let level: String
    let message: String
    let message_body: String?
    let raw: String
    let export_header: String?
    let preview: String
    let bytes: UInt64
    let truncated: Bool
    let highlights: [TextHighlight]
    let matching_rules: [Int]
    let search_matches: [MinimapMatch]
    let match_previews: [HighlightPreview]
    let channel: String?
    let context_json: String?
    let exceptions: [LogException]

    var time: String { timestamp.map { (time_group ? Format.secondTime : Format.time).string(from: Date(milliseconds: $0)) } ?? "—" }
    var day: String { timestamp.map { Format.logDay.string(from: Date(milliseconds: $0)) } ?? "" }
    var preferredExceptionIndex: Int {
        exceptions.firstIndex { $0.hasProjectFrames }
            ?? exceptions.firstIndex { $0.frames.contains { !$0.file.isEmpty } }
            ?? 0
    }
    var preferredException: LogException? {
        let index = preferredExceptionIndex
        return exceptions.indices.contains(index) ? exceptions[index] : nil
    }
}

struct LogFrame: Decodable, Identifiable {
    let number: Int
    let file: String
    let line: UInt64?
    let call: String
    let application: Bool
    var id: Int { number }
    var shortFile: String {
        for directory in ["/app/", "/routes/", "/resources/", "/vendor/", "/public/"] {
            if let range = file.range(of: directory) { return String(file[range.lowerBound...].dropFirst()) }
        }
        return file.isEmpty ? "{main}" : file
    }
}

struct LogException: Decodable {
    let class_name: String
    let message: String
    let location: String?
    let frames: [LogFrame]
    var shortName: String { class_name.components(separatedBy: "\\").last ?? class_name }
    var hasProjectFrames: Bool { frames.contains { $0.application && $0.file != "Command line code" } }
}

enum Format {
    static let time: DateFormatter = { let value = DateFormatter(); value.dateFormat = "HH:mm:ss.SSS"; return value }()
    static let secondTime: DateFormatter = { let value = DateFormatter(); value.dateFormat = "HH:mm:ss"; return value }()
    static let logDay: DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier: "en_GB")
        value.timeZone = .autoupdatingCurrent
        value.setLocalizedDateFormatFromTemplate("EEE d MMM yyyy")
        return value
    }()
    static let date: DateFormatter = { let value = DateFormatter(); value.dateFormat = "d MMM yyyy, HH:mm:ss"; return value }()
    static let shortDate: DateFormatter = { let value = DateFormatter(); value.dateFormat = "d MMM, HH:mm"; return value }()
    static let timelineInterval: DateIntervalFormatter = {
        let value = DateIntervalFormatter()
        value.locale = .autoupdatingCurrent
        value.timeZone = .autoupdatingCurrent
        value.dateStyle = .medium
        value.timeStyle = .medium
        value.dateTemplate = "dMMMyyyyHHmmssSSSz"
        return value
    }()
    static let number: NumberFormatter = { let value = NumberFormatter(); value.numberStyle = .decimal; return value }()
    static func count(_ value: Int) -> String { number.string(from: NSNumber(value: value)) ?? "\(value)" }
    static func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file) }
}

extension Date {
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int64 { Int64(timeIntervalSince1970 * 1000) }
}

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func consumeString(_ pointer: UnsafeMutablePointer<CChar>?) -> Data {
    guard let pointer else { return Data() }
    defer { lumen_free_string(pointer) }
    return Data(String(cString: pointer).utf8)
}

func engineError(_ pointer: UnsafeMutablePointer<CChar>?) -> EngineError {
    let data = consumeString(pointer)
    let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
    return EngineError(message: value?["error"] ?? "The log could not be read.")
}

final class LogIndex: @unchecked Sendable {
    let id = UUID()
    let handle: UnsafeMutableRawPointer
    init(path: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = path.withCString({ lumen_open($0, &error) }) else { throw engineError(error) }
        self.handle = handle
    }
    init(refreshing previous: LogIndex) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = lumen_refresh(previous.handle, &error) else { throw engineError(error) }
        self.handle = handle
    }
    deinit { lumen_free_index(handle) }
}

struct TimeGroupPage: Decodable {
    let text: String
    let start: Int
    let end: Int
    let total: Int
    let next: Int?
    let truncated: Bool
}

final class EntrySearch: Identifiable {
    let id = UUID()
    let results: LogResults
    let colourRule: HighlightRule

    init(results: LogResults, text: String) {
        self.results = results
        colourRule = HighlightRule(text: text, enabled: false, colour: 0)
    }
}

final class LogResults: @unchecked Sendable {
    let handle: UnsafeMutableRawPointer
    let summary: LogSummary
    private let indexID: UUID
    private let filterKey: Data
    private let searchText: String
    private var cache: [Int: LogRow] = [:]

    convenience init(index: LogIndex, config: [String: Any]) throws {
        let filterKey = try Self.filterKey(for: config)
        let data = try JSONSerialization.data(withJSONObject: config)
        let config = String(decoding: data, as: UTF8.self)
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = config.withCString({ lumen_query(index.handle, $0, &error) }) else { throw engineError(error) }
        try self.init(handle: handle, indexID: index.id, filterKey: filterKey)
    }

    convenience init(regrouping previous: LogResults, config: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: config)
        let config = String(decoding: data, as: UTF8.self)
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = config.withCString({ lumen_regroup(previous.handle, $0, &error) }) else { throw engineError(error) }
        try self.init(handle: handle, indexID: previous.indexID, filterKey: previous.filterKey)
    }

    private static func filterKey(for config: [String: Any]) throws -> Data {
        var filters = config
        for key in ["group_duplicates", "groups_expanded", "expanded_groups"] { filters.removeValue(forKey: key) }
        return try JSONSerialization.data(withJSONObject: filters, options: [.sortedKeys])
    }

    func canRegroup(index: LogIndex, config: [String: Any]) -> Bool {
        indexID == index.id && (try? Self.filterKey(for: config)) == filterKey
    }

    private init(handle: UnsafeMutableRawPointer, indexID: UUID, filterKey: Data) throws {
        self.handle = handle
        self.indexID = indexID
        self.filterKey = filterKey
        let config = (try? JSONSerialization.jsonObject(with: filterKey)) as? [String: Any]
        searchText = config?["search"] as? String ?? ""
        do {
            summary = try JSONDecoder().decode(LogSummary.self, from: consumeString(lumen_summary(handle)))
        } catch {
            lumen_free_results(handle)
            throw error
        }
    }

    // Row cache is confined to the main thread; the immutable Rust result is shared.
    func row(_ position: Int, detail: Bool = false) -> LogRow? {
        if !detail, let row = cache[position] { return row }
        let row = try? JSONDecoder().decode(LogRow.self, from: consumeString(lumen_row(handle, position, detail)))
        if !detail, let row {
            if cache.count > 1500 { cache.removeAll(keepingCapacity: true) }
            cache[position] = row
        }
        return row
    }

    func entryID(at position: Int) -> Int? {
        let id = lumen_entry_id(handle, position)
        return id >= 0 && id < summary.total ? id : nil
    }

    func timeGroupPage(id: Int, start: Int) throws -> TimeGroupPage {
        let data = consumeString(lumen_time_group_page(handle, id, start))
        if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let message = object["error"] as? String {
            throw EngineError(message: message)
        }
        return try JSONDecoder().decode(TimeGroupPage.self, from: data)
    }

    func openingSearch() -> EntrySearch? {
        searchText.isEmpty ? nil : EntrySearch(results: self, text: searchText)
    }

    func searchMatches(in text: String) -> [MinimapMatch] {
        let data = text.withCString { consumeString(lumen_search_text(handle, $0)) }
        return (try? JSONDecoder().decode([MinimapMatch].self, from: data)) ?? []
    }

    func position(forEntryID id: Int) -> Int? {
        let position = lumen_entry_position(handle, id)
        return position >= 0 && position < summary.visible ? position : nil
    }

    func visiblePosition(forEntryID id: Int) -> Int? {
        guard let position = position(forEntryID: id), entryID(at: position) == id else { return nil }
        return position
    }

    func exportIDs(in positions: IndexSet? = nil) throws -> [Int] {
        let data: Data
        if let positions {
            let selection = String(decoding: try JSONSerialization.data(withJSONObject: Array(positions)), as: UTF8.self)
            data = selection.withCString { consumeString(lumen_export_ids(handle, $0)) }
        } else { data = consumeString(lumen_export_ids(handle, nil)) }
        return try JSONDecoder().decode([Int].self, from: data)
    }

    func forEachRawEntry(in positions: IndexSet? = nil, includingFormatHeaders: Bool = false, _ body: (String) throws -> Void) throws {
        struct ExportEntry: Decodable {
            let raw: String
            let export_header: String?
            let truncated: Bool
        }
        var previousHeader: String?
        for id in try exportIDs(in: positions) {
            guard let row = try? JSONDecoder().decode(ExportEntry.self, from: consumeString(lumen_export_entry(handle, id))) else {
                throw EngineError(message: "A selected entry could not be read. The operation was cancelled.")
            }
            guard !row.truncated else {
                throw EngineError(message: "An entry exceeds the 16 MiB detail limit. The operation was cancelled to avoid losing data.")
            }
            if includingFormatHeaders {
                if let header = row.export_header, header != previousHeader {
                    try body(header)
                    previousHeader = header
                } else if row.raw.hasPrefix("#Fields:") {
                    previousHeader = row.raw
                }
            }
            try body(row.raw)
        }
    }

    func highlights(in text: String) -> [TextHighlight] {
        let data = text.withCString { consumeString(lumen_highlight_text(handle, $0)) }
        return (try? JSONDecoder().decode([TextHighlight].self, from: data)) ?? []
    }

    func minimapFraction(at row: Int) -> Double { lumen_minimap_fraction(handle, row) }
    func minimapSamples(count: Int) -> [MinimapSample] {
        (try? JSONDecoder().decode([MinimapSample].self, from: consumeString(lumen_minimap_samples(handle, count)))) ?? []
    }
    func minimapRow(at fraction: Double) -> Int? {
        let row = lumen_minimap_row(handle, fraction)
        return row >= 0 && row < summary.visible ? row : nil
    }

    deinit { lumen_free_results(handle) }
}

final class TextHighlighter {
    let rules: [HighlightRule]
    private let handle: UnsafeMutableRawPointer?

    init(rules: [HighlightRule]) {
        self.rules = rules
        var error: UnsafeMutablePointer<CChar>?
        let data = (try? JSONSerialization.data(withJSONObject: ["rules": rules.map(\.config)])) ?? Data()
        handle = String(decoding: data, as: UTF8.self).withCString { lumen_create_highlighter($0, &error) }
        if let error { lumen_free_string(error) }
    }

    func highlights(in text: String) -> [TextHighlight] {
        guard let handle else { return [] }
        let data = text.withCString { consumeString(lumen_highlighter_text(handle, $0)) }
        return (try? JSONDecoder().decode([TextHighlight].self, from: data)) ?? []
    }

    deinit { if let handle { lumen_free_highlighter(handle) } }
}

struct TimelineSnapshot {
    let indexID: UUID
    let config: Data
    let summary: LogSummary

    static func make(index: LogIndex, config: [String: Any], results: LogResults, previous: TimelineSnapshot?) throws -> TimelineSnapshot {
        var context = config
        context.removeValue(forKey: "from")
        context.removeValue(forKey: "to")
        // Highlight colours alone do not filter the chart or require a full-file scan.
        if context["only_matches"] as? Bool != true { context["rules"] = [[String: Any]]() }
        let key = try JSONSerialization.data(withJSONObject: context, options: [.sortedKeys])
        if let previous, previous.indexID == index.id, previous.config == key { return previous }
        let summary: LogSummary
        if context.count == config.count { summary = results.summary }
        else { summary = try LogResults(index: index, config: context).summary }
        return TimelineSnapshot(indexID: index.id, config: key, summary: summary)
    }
}

struct LogDocument: Identifiable {
    let id = UUID()
    var contentID = UUID()
    let url: URL
    var index: LogIndex
    var results: LogResults
    var timeline: TimelineSnapshot? = nil
    var bookmarks: Set<Int> = []
    var name: String { url.lastPathComponent }
}

private struct LogFileStamp: Equatable {
    let size: UInt64
    let modified: Date
    let identity: String

    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date,
              let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        self.size = size.uint64Value
        self.modified = modified
        identity = "\(attributes[.systemNumber] as? NSNumber ?? 0):\(inode)"
    }
}

private final class LiveLogWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []

    init(url: URL, onChange: @escaping () -> Void) {
        // Watching the directory also catches a new file created after rotation.
        for target in [url, url.deletingLastPathComponent()] {
            let descriptor = Darwin.open(target.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke], queue: .main)
            source.setEventHandler(handler: onChange)
            source.setCancelHandler { Darwin.close(descriptor) }
            source.activate()
            sources.append(source)
        }
    }

    deinit { sources.forEach { $0.cancel() } }
}

final class Workspace: ObservableObject {
    @Published var folders: [LogFolder] = []
    @Published var folderSearch = ""
    @Published var folderBusy = false
    @Published var expandedFolders: Set<URL> = []
    var loadingFolderPaths: Set<String> = []
    @Published var documents: [LogDocument] = []
    @Published var activeID: UUID?
    @Published var rules: [HighlightRule] = []
    @Published var search = ""
    @Published var searchRegex = false
    @Published var searchCaseSensitive = false
    @Published var onlyMatches = false
    @Published var matchAll = false
    @Published var selectedLevels: Set<String> = []
    @Published var dateEnabled = false
    @Published var from = Date()
    @Published var to = Date()
    @Published var bookmarksOnly = false
    @Published var follow = true { didSet { if follow != oldValue { configureLiveUpdates() } } }
    @Published var autoScroll = true {
        didSet {
            if autoScroll && follow { scrollToLatest() }
            else if !autoScroll { scrollTarget = nil }
        }
    }
    @Published private(set) var waitingForLiveFile = false
    @Published var inspectorVisible = true
    @Published var timelineVisible = UserDefaults.standard.object(forKey: "timelineVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(timelineVisible, forKey: "timelineVisible") }
    }
    @Published var minimapVisible = UserDefaults.standard.object(forKey: "minimapVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(minimapVisible, forKey: "minimapVisible") }
    }
    @Published var highlightRevealID = UUID()
    @Published var entryFindRequest: UUID?
    @Published var selectedPosition: Int?
    @Published private(set) var selectedPositions = IndexSet()
    @Published var selectedRow: LogRow?
    @Published var expanded: Set<Int> = []
    @Published private(set) var groupsExpanded = UserDefaults.standard.bool(forKey: "groupsExpanded")
    @Published private(set) var mergeSameTime = UserDefaults.standard.bool(forKey: "mergeSameTime")
    private(set) var groupingRevision = UUID()
    private var toggledGroups: Set<Int> = []
    @Published var busy = false
    @Published var error: String?
    @Published var revision = UUID()
    @Published var scrollTarget: Int?
    @Published var recentPaths: [String] = UserDefaults.standard.stringArray(forKey: "recentLogs") ?? []
    @Published var searchFocused = false
    @Published var toast: String?
    @Published var appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "system") ?? .system {
        didSet {
            if !CommandLine.arguments.contains("--snapshot") { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
            NSApp.appearance = appearance == .system ? nil : NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
            revision = UUID()
        }
    }
    @Published var fontSize = UserDefaults.standard.object(forKey: "logFontSize") as? Double ?? 13 {
        didSet { UserDefaults.standard.set(fontSize, forKey: "logFontSize"); revision = UUID() }
    }
    @Published var wrapMessages = true { didSet { revision = UUID() } }
    private let worker = DispatchQueue(label: "app.lumen.index", qos: .userInitiated)
    private var pendingQuery: DispatchWorkItem?
    private var generation = 0
    private var timer: Timer?
    private var followInFlight = false
    private var liveSession = 0
    private var liveWatcher: LiveLogWatcher?
    private var watchedIdentity: String?
    private var liveDebounce: DispatchWorkItem?
    private var lastFileStamps: [UUID: LogFileStamp] = [:]
    private var openingPaths: Set<String> = []
    private var cachedTextHighlighter: TextHighlighter?
    private(set) var entryWindows: [EntryInspection.Key: EntryInspectorWindowController] = [:]

    var textHighlighter: TextHighlighter {
        if let cachedTextHighlighter, cachedTextHighlighter.rules == rules { return cachedTextHighlighter }
        let highlighter = TextHighlighter(rules: rules)
        cachedTextHighlighter = highlighter
        return highlighter
    }

    var active: LogDocument? { documents.first { $0.id == activeID } }
    var results: LogResults? { active?.results }
    var summary: LogSummary? { results?.summary }
    var timelineSummary: LogSummary? { active?.timeline?.summary ?? summary }
    var timelineSelection: DateInterval? {
        guard dateEnabled, from <= to else { return nil }
        return DateInterval(start: from, end: to)
    }
    var activePosition: Int? { documents.firstIndex { $0.id == activeID } }

    init() {
        if let data = UserDefaults.standard.data(forKey: "highlightRules"),
           let saved = try? JSONDecoder().decode([HighlightRule].self, from: data) { rules = saved }
        // A fallback catches missed notifications and temporary file disappearance.
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.pollFile() }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    deinit { timer?.invalidate(); liveDebounce?.cancel() }

    var config: [String: Any] {
        var value: [String: Any] = ["rules": rules.map(\.config), "search": search,
            "search_regex": searchRegex, "case_sensitive": searchCaseSensitive,
            "only_matches": onlyMatches, "match_all": matchAll, "levels": Array(selectedLevels),
            "group_duplicates": true, "merge_same_time": mergeSameTime,
            "groups_expanded": mergeSameTime ? false : groupsExpanded, "expanded_groups": mergeSameTime ? [] : Array(toggledGroups)]
        if dateEnabled { value["from"] = from.milliseconds; value["to"] = to.milliseconds }
        if bookmarksOnly { value["bookmarks"] = Array(active?.bookmarks ?? []) }
        return value
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Open log files"
        panel.prompt = "Open logs"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            if response == .OK { panel.urls.forEach { self?.open($0) } }
        }
    }

    func open(_ url: URL) {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { openFolder(url); return }
        if let existing = documents.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            activate(existing.id); return
        }
        let path = url.standardizedFileURL.path
        guard openingPaths.insert(path).inserted else { return }
        busy = true
        error = nil
        let initialConfig: [String: Any] = ["rules": rules.map(\.config)]
        worker.async { [weak self] in
            do {
                let index = try LogIndex(path: url.path)
                let results = try LogResults(index: index, config: initialConfig)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.openingPaths.remove(path)
                    let document = LogDocument(url: url, index: index, results: results)
                    self.documents.append(document)
                    self.busy = false
                    self.activate(document.id)
                    self.recentPaths.removeAll { $0 == url.path }
                    self.recentPaths.insert(url.path, at: 0)
                    self.recentPaths = Array(self.recentPaths.prefix(8))
                    UserDefaults.standard.set(self.recentPaths, forKey: "recentLogs")
                }
            } catch {
                DispatchQueue.main.async { self?.openingPaths.remove(path); self?.busy = false; self?.error = error.localizedDescription }
            }
        }
    }

    func activate(_ id: UUID) {
        activeID = id
        toggledGroups.removeAll()
        clearSelection(); expanded.removeAll()
        if let minimum = summary?.from { from = Date(milliseconds: minimum) }
        if let maximum = summary?.to { to = Date(milliseconds: maximum) }
        revision = UUID()
        configureLiveUpdates()
        scheduleQuery()
    }

    func close(_ id: UUID) {
        documents.removeAll { $0.id == id }
        lastFileStamps.removeValue(forKey: id)
        if activeID == id {
            generation += 1; pendingQuery?.cancel(); busy = false
            activeID = nil
            clearSelection()
            if let document = documents.last { activate(document.id) }
            else { configureLiveUpdates() }
        }
    }

    func setAllGroups(expanded: Bool) {
        guard !mergeSameTime else { return }
        autoScroll = false
        groupsExpanded = expanded
        UserDefaults.standard.set(expanded, forKey: "groupsExpanded")
        toggledGroups.removeAll()
        scheduleQuery(preservingEntries: true)
    }

    func setMergeSameTime(_ enabled: Bool) {
        guard enabled != mergeSameTime else { return }
        autoScroll = false
        mergeSameTime = enabled
        UserDefaults.standard.set(enabled, forKey: "mergeSameTime")
        toggledGroups.removeAll()
        scheduleQuery(preservingEntries: true)
    }

    func toggleGroup(_ id: Int) {
        autoScroll = false
        if toggledGroups.contains(id) { toggledGroups.remove(id) }
        else { toggledGroups.insert(id) }
        scheduleQuery(preservingEntries: true)
    }

    func scheduleQuery(preservingEntries: Bool = false) {
        generation += 1
        let requestedGeneration = generation
        pendingQuery?.cancel()
        guard let document = active else { busy = false; return }
        busy = true
        let config = self.config
        let selectedIDs = preservingEntries ? selectedPositions.compactMap { results?.entryID(at: $0) } : []
        let primaryID = preservingEntries ? selectedPosition.flatMap { results?.entryID(at: $0) } : nil
        let previewIDs = preservingEntries ? expanded.compactMap { results?.entryID(at: $0) } : []
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { if self.generation == requestedGeneration { self.busy = true } }
            do {
                let results: LogResults
                let timeline: TimelineSnapshot?
                if preservingEntries && document.results.canRegroup(index: document.index, config: config) {
                    results = try LogResults(regrouping: document.results, config: config)
                    timeline = document.timeline
                } else {
                    results = try LogResults(index: document.index, config: config)
                    timeline = try TimelineSnapshot.make(index: document.index, config: config, results: results, previous: document.timeline)
                }
                DispatchQueue.main.async {
                    guard self.generation == requestedGeneration, self.activeID == document.id,
                          let at = self.documents.firstIndex(where: { $0.id == document.id }) else { return }
                    self.documents[at].timeline = timeline
                    self.documents[at].results = results
                    if preservingEntries {
                        self.select(IndexSet(selectedIDs.compactMap { results.position(forEntryID: $0) }),
                                    primary: primaryID.flatMap { results.position(forEntryID: $0) })
                        self.expanded = Set(previewIDs.compactMap { results.visiblePosition(forEntryID: $0) })
                        self.groupingRevision = UUID()
                    } else {
                        self.clearSelection()
                        self.expanded.removeAll()
                    }
                    self.revision = UUID(); self.busy = false; self.error = nil
                    if self.follow && self.autoScroll { self.scrollToLatest() }
                    self.pollFile()
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.generation == requestedGeneration else { return }
                    self.error = error.localizedDescription; self.busy = false
                }
            }
        }
        pendingQuery = work
        worker.asyncAfter(deadline: .now() + (preservingEntries ? 0 : 0.22), execute: work)
    }

    func updateRules() {
        if let data = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(data, forKey: "highlightRules") }
        scheduleQuery()
    }

    func addRule(_ text: String = "") {
        let colour = rules.last.map { ($0.colour + 1) % Palette.highlights.count } ?? 0
        rules.append(HighlightRule(text: text, colour: colour))
        updateRules()
    }

    func highlightedText(_ text: String, highlights: [TextHighlight]? = nil) -> AttributedString {
        var attributed = AttributedString(text)
        for highlight in highlights ?? textHighlighter.highlights(in: text) {
            guard rules.indices.contains(highlight.rule),
                  let range = Range(NSRange(location: highlight.start, length: highlight.length), in: text),
                  let start = AttributedString.Index(range.lowerBound, within: attributed),
                  let end = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            let colour = Syntax.highlightColour(highlight, rules: rules)
            attributed[start..<end].foregroundColor = Color(nsColor: colour)
            attributed[start..<end].backgroundColor = Color(nsColor: Syntax.highlightBackgroundColour(highlight, rules: rules))
        }
        return attributed
    }

    func linkedText(_ text: String) -> AttributedString {
        var attributed = highlightedText(text)
        for reference in SourceReference.find(in: text) {
            guard let range = Range(reference.range, in: text),
                  let start = AttributedString.Index(range.lowerBound, within: attributed),
                  let end = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[start..<end].link = reference.location.link
            attributed[start..<end].underlineStyle = .single
        }
        return attributed
    }

    func openSource(_ location: SourceLocation, relativeTo logURL: URL?) {
        SourceOpener.open(location, relativeTo: logURL) { [weak self] message in self?.error = message }
    }

    func select(_ position: Int) {
        select(IndexSet(integer: position), primary: position)
    }

    func select(_ positions: IndexSet, primary: Int? = nil) {
        let valid = positions.intersection(IndexSet(integersIn: 0..<(summary?.visible ?? 0)))
        let focus = primary.flatMap { valid.contains($0) ? $0 : nil }
            ?? selectedPosition.flatMap { valid.contains($0) ? $0 : nil } ?? valid.first
        selectedPositions = valid
        selectedPosition = focus
        selectedRow = focus.flatMap { results?.row($0, detail: true) }
    }

    func clearSelection() {
        selectedPositions = IndexSet()
        selectedPosition = nil
        selectedRow = nil
    }

    func showEntryDetails(_ position: Int) {
        guard position >= 0, let count = summary?.visible, position < count else { return }
        autoScroll = false
        select(position)
        inspectorVisible = true
        scrollTarget = position
    }

    func inspectorWindow(for position: Int) -> EntryInspectorWindowController? {
        guard let document = active, position >= 0, position < document.results.summary.visible,
              let row = document.results.row(position, detail: true) else { return nil }
        autoScroll = false
        select(position)
        let key = EntryInspection.Key(documentID: document.id, contentID: document.contentID, entryID: row.id)
        if let existing = entryWindows[key] {
            existing.inspection.row = row
            existing.inspection.results = document.results
            existing.inspection.openingSearch = document.results.openingSearch()
            return existing
        }
        let inspection = EntryInspection(key: key, url: document.url, row: row, results: document.results)
        let controller = EntryInspectorWindowController(workspace: self, inspection: inspection)
        controller.onClose = { [weak self] in self?.entryWindows.removeValue(forKey: key) }
        entryWindows[key] = controller
        return controller
    }

    func openEntryWindow(_ position: Int) { inspectorWindow(for: position)?.showWindow(nil) }

    func showHighlightMatches(_ position: Int) {
        showEntryDetails(position)
        highlightRevealID = UUID()
    }

    func toggleBookmark(_ id: Int, documentID: UUID? = nil, contentID: UUID? = nil) {
        guard let targetID = documentID ?? activeID,
              let at = documents.firstIndex(where: { $0.id == targetID }),
              contentID == nil || documents[at].contentID == contentID else { return }
        if documents[at].bookmarks.contains(id) { documents[at].bookmarks.remove(id) }
        else { documents[at].bookmarks.insert(id) }
        if bookmarksOnly && targetID == activeID { scheduleQuery() }
        revision = UUID()
    }

    func jumpMatch(backwards: Bool = false) {
        guard let matches = summary?.matches, !matches.isEmpty else { return }
        let current = selectedPosition ?? (backwards ? Int.max : -1)
        let next = backwards ? (matches.last { $0 < current } ?? matches.last!) : (matches.first { $0 > current } ?? matches.first!)
        scrollTarget = next
        select(next)
    }

    func resetFilters() {
        search = ""; selectedLevels.removeAll(); dateEnabled = false
        onlyMatches = false; bookmarksOnly = false
        scheduleQuery()
    }

    func refresh() {
        refresh(automatically: false)
    }

    private func refresh(automatically: Bool, stamp: LogFileStamp? = nil) {
        guard let document = active, !followInFlight else { return }
        followInFlight = true; busy = true
        generation += 1
        let requestedGeneration = generation
        let requestedSession = liveSession
        let requestedStamp = stamp ?? LogFileStamp(document.url)
        let config = self.config
        worker.async { [weak self] in
            do {
                let index = try LogIndex(refreshing: document.index)
                let firstResults = try LogResults(index: index, config: config)
                let results: LogResults
                var appliedConfig = config
                if firstResults.summary.reset_bookmarks {
                    if config["bookmarks"] != nil { appliedConfig["bookmarks"] = [Int]() }
                    appliedConfig["expanded_groups"] = [Int]()
                    results = try LogResults(index: index, config: appliedConfig)
                } else { results = firstResults }
                let timeline = try TimelineSnapshot.make(index: index, config: appliedConfig, results: results, previous: document.timeline)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.followInFlight = false
                    // Pausing or switching files discards an automatic refresh
                    // that was already running, so the paused view stays still.
                    guard !automatically || (self.follow && self.liveSession == requestedSession) else {
                        if self.generation == requestedGeneration { self.busy = false }
                        self.pollFile()
                        return
                    }
                    guard let at = self.documents.firstIndex(where: { $0.id == document.id }) else { self.busy = false; return }
                    self.documents[at].index = index
                    self.lastFileStamps[document.id] = requestedStamp
                    if results.summary.reset_bookmarks {
                        self.documents[at].bookmarks.removeAll()
                        self.documents[at].contentID = UUID()
                        self.toggledGroups.removeAll()
                    }
                    if self.generation == requestedGeneration, self.activeID == document.id {
                        let previousResults = self.results
                        let selectedIDs = self.selectedPositions.compactMap { previousResults?.entryID(at: $0) }
                        let primaryID = self.selectedPosition.flatMap { previousResults?.entryID(at: $0) }
                        let previewIDs = self.expanded.compactMap { previousResults?.entryID(at: $0) }
                        self.documents[at].timeline = timeline
                        self.documents[at].results = results
                        if !automatically || results.summary.reset_bookmarks {
                            self.expanded.removeAll()
                        } else { self.expanded = Set(previewIDs.compactMap { results.visiblePosition(forEntryID: $0) }) }
                        self.revision = UUID(); self.busy = false; self.error = nil
                        if self.follow && self.autoScroll { self.scrollToLatest() }
                        // Append-only refreshes retain entry IDs; grouping can move rows.
                        // A rebuild clears the entire selection so it cannot target new content.
                        if !results.summary.reset_bookmarks {
                            self.select(IndexSet(selectedIDs.compactMap { results.position(forEntryID: $0) }),
                                        primary: primaryID.flatMap { results.position(forEntryID: $0) })
                        } else { self.clearSelection() }
                        self.pollFile()
                    } else if self.activeID == document.id { self.scheduleQuery() }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.followInFlight = false
                    guard self.activeID == document.id,
                          !automatically || (self.follow && self.liveSession == requestedSession) else {
                        if self.generation == requestedGeneration { self.busy = false }
                        self.pollFile()
                        return
                    }
                    guard self.generation == requestedGeneration else { return }
                    self.busy = false
                    if automatically, LogFileStamp(document.url) == nil {
                        self.waitingForLiveFile = true
                    } else {
                        self.error = error.localizedDescription
                        if automatically { self.follow = false }
                    }
                }
            }
        }
    }

    func toggleLiveUpdates() { follow.toggle() }

    func jumpToLive() {
        autoScroll = true
        if !follow { follow = true }
        scrollToLatest()
    }

    func scrollToLatest() {
        guard let latest = summary?.latest_position else { return }
        scrollTarget = latest
    }

    private func configureLiveUpdates() {
        liveSession += 1
        liveDebounce?.cancel()
        liveDebounce = nil
        liveWatcher = nil; watchedIdentity = nil
        waitingForLiveFile = false
        guard follow, let document = active else { scrollTarget = nil; return }
        installLiveWatcher(document.url, identity: LogFileStamp(document.url)?.identity)
        if autoScroll { scrollToLatest() }
        queueLiveCheck()
    }

    private func installLiveWatcher(_ url: URL, identity: String?) {
        watchedIdentity = identity
        liveWatcher = LiveLogWatcher(url: url) { [weak self] in self?.queueLiveCheck() }
    }

    private func queueLiveCheck() {
        guard follow else { return }
        // Coalesce bursts without delaying a continuously written log forever.
        guard liveDebounce == nil else { return }
        let check = DispatchWorkItem { [weak self] in
            self?.liveDebounce = nil
            self?.pollFile()
        }
        liveDebounce = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
    }

    private func pollFile() {
        guard follow, let document = active else { return }
        guard let stamp = LogFileStamp(document.url) else {
            if !waitingForLiveFile { waitingForLiveFile = true }
            return
        }
        if waitingForLiveFile { waitingForLiveFile = false }
        if watchedIdentity != stamp.identity { installLiveWatcher(document.url, identity: stamp.identity) }
        guard !busy, !followInFlight, lastFileStamps[document.id] != stamp else { return }
        refresh(automatically: true, stamp: stamp)
    }

    func copySelected() {
        guard let results, !selectedPositions.isEmpty else { return }
        copyEntries(results: results, positions: selectedPositions)
    }

    func copyEntries(results: LogResults, positions: IndexSet) {
        busy = true
        worker.async { [weak self] in
            do {
                var text = ""
                var first = true
                let count = try results.exportIDs(in: positions).count
                try results.forEachRawEntry(in: positions) { raw in
                    if first { first = false } else { text += "\n" }
                    text += raw
                }
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    self?.busy = false
                    self?.showToast(count == 1 ? "Entry copied" : "\(Format.count(count)) entries copied")
                }
            } catch {
                DispatchQueue.main.async { self?.busy = false; self?.error = error.localizedDescription }
            }
        }
    }

    func copyEntry(_ row: LogRow) {
        guard !row.truncated else {
            error = "This entry exceeds the 16 MiB detail limit. Copy was cancelled to avoid losing data."
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.raw, forType: .string)
        showToast("Entry copied")
    }

    func showToast(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.toast = nil }
    }

    func openDemo() {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "log") else { return }
        if rules.isEmpty {
            rules = [HighlightRule(text: "payment", colour: 0), HighlightRule(text: "timeout|refused", regex: true, colour: 1), HighlightRule(text: "request_id", colour: 2)]
        }
        open(url)
    }

    func exportVisible() {
        exportEntries(name: "filtered.log", message: "Filtered log exported")
    }

    func exportSelected() {
        guard !selectedPositions.isEmpty else { return }
        exportEntries(positions: selectedPositions, name: "selected.log", message: "Selected entries exported")
    }

    private func exportEntries(positions: IndexSet? = nil, name: String, message: String) {
        guard let results else { return }
        let sourceURL = active?.url.resolvingSymlinksInPath()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard url.resolvingSymlinksInPath() != sourceURL,
                  self?.documents.contains(where: { $0.url.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() }) != true else {
                self?.error = "Choose a different export file so the source log stays intact."
                return
            }
            self?.busy = true
            self?.worker.async {
                do {
                    // Write to a sibling temporary file, then replace the destination atomically.
                    let temporary = url.deletingLastPathComponent().appendingPathComponent(".lumen-\(UUID().uuidString)")
                    FileManager.default.createFile(atPath: temporary.path, contents: nil)
                    let file = try FileHandle(forWritingTo: temporary)
                    defer { try? file.close(); try? FileManager.default.removeItem(at: temporary) }
                    try results.forEachRawEntry(in: positions, includingFormatHeaders: true) { raw in
                        try file.write(contentsOf: Data((raw + "\n").utf8))
                    }
                    try file.close()
                    if FileManager.default.fileExists(atPath: url.path) {
                        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
                    } else { try FileManager.default.moveItem(at: temporary, to: url) }
                    DispatchQueue.main.async { self?.busy = false; self?.showToast(message) }
                } catch {
                    DispatchQueue.main.async { self?.busy = false; self?.error = error.localizedDescription }
                }
            }
        }
    }
}
