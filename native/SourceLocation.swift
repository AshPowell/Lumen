import AppKit
import Foundation

struct SourceLocation: Equatable {
    let path: String
    let line: UInt64
    var column: UInt64? = nil

    init(path: String, line: UInt64, column: UInt64? = nil) {
        self.path = path
        self.line = max(1, line)
        self.column = column.map { max(1, $0) }
    }

    init?(link: URL) {
        guard link.scheme == "lumen-source", link.host == "open",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
              let path = items.first(where: { $0.name == "path" })?.value, !path.isEmpty,
              let value = items.first(where: { $0.name == "line" })?.value,
              let line = UInt64(value) else { return nil }
        self.init(path: path, line: line, column: items.first(where: { $0.name == "column" })?.value.flatMap(UInt64.init))
    }

    var link: URL {
        var components = URLComponents()
        components.scheme = "lumen-source"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: path), URLQueryItem(name: "line", value: String(line))]
        if let column { components.queryItems?.append(URLQueryItem(name: "column", value: String(column))) }
        return components.url!
    }

    func editorURL(file: URL) -> URL? {
        var components = URLComponents()
        components.scheme = "vscode"
        components.host = "file"
        components.path = file.path + ":\(line)" + (column.map { ":\($0)" } ?? "")
        return components.url
    }
}

struct SourceReference {
    let range: NSRange
    let location: SourceLocation

    // Require a filename extension and a line number, avoiding URLs, timestamps
    // and ordinary numbers. Quoted paths may contain spaces; JSON-escaped slashes
    // are decoded only for opening, leaving the displayed log untouched.
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_/:.\\-])(?:["']([^"'\r\n]+\.[A-Za-z][A-Za-z0-9]*)["']|((?:[A-Za-z]:)?[\p{L}\p{N}_~./\\@%+\-]*[\p{L}\p{N}_~@%+\-]\.[A-Za-z][A-Za-z0-9]*))(?::([1-9][0-9]*)(?::([1-9][0-9]*))?|\(([1-9][0-9]*)(?:,\s*([1-9][0-9]*))?\)|\s+on\s+line\s+([1-9][0-9]*))(?![0-9])"#)

    static func find(in text: String) -> [SourceReference] {
        let original = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: original.length)).compactMap { match in
            let pathRange = match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1)
            let lineRange = [3, 5, 7].map { match.range(at: $0) }.first { $0.location != NSNotFound }!
            guard let line = UInt64(original.substring(with: lineRange)) else { return nil }
            let column = [4, 6].map { match.range(at: $0) }.first { $0.location != NSNotFound }
                .flatMap { UInt64(original.substring(with: $0)) }
            let path = original.substring(with: pathRange).replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\\\", with: "\\")
            return SourceReference(range: match.range, location: SourceLocation(path: path, line: line, column: column))
        }
    }

    static func addLinks(to text: NSMutableAttributedString, references: [SourceReference], offset: Int = 0) {
        let documentRange = NSRange(location: offset, length: text.length)
        var lower = 0
        var upper = references.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if NSMaxRange(references[middle].range) <= offset { lower = middle + 1 }
            else { upper = middle }
        }
        for reference in references.dropFirst(lower) {
            if reference.range.location >= NSMaxRange(documentRange) { break }
            let overlap = NSIntersectionRange(reference.range, documentRange)
            guard overlap.length > 0 else { continue }
            text.addAttributes([.link: reference.location.link, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                .toolTip: "Open \(reference.location.path):\(reference.location.line) in VS Code"],
                               range: NSRange(location: overlap.location - offset, length: overlap.length))
        }
    }
}

enum SourceOpener {
    static func open(_ location: SourceLocation, relativeTo logURL: URL?, reportError: @escaping (String) -> Void) {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") != nil else {
            reportError("Install Visual Studio Code to open source file links.")
            return
        }
        let launch: (URL) -> Void = { file in
            guard let url = location.editorURL(file: file) else { return }
            NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { DispatchQueue.main.async { reportError("Could not open VS Code: \(error.localizedDescription)") } }
            }
        }
        if let file = resolve(location.path, relativeTo: logURL) { launch(file); return }

        let panel = NSOpenPanel()
        panel.title = "Locate source file"
        panel.message = "Choose the local copy of \(location.path). Lumen will remember the matching folder paths for other source links."
        panel.prompt = "Open in VS Code"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.nameFieldStringValue = (location.path as NSString).lastPathComponent
        panel.begin { response in
            guard response == .OK, let file = panel.url else { return }
            remember(loggedPath: location.path, localPath: file.path)
            launch(file)
        }
    }

    static func resolve(_ path: String, relativeTo logURL: URL?) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        let mappings = UserDefaults.standard.dictionary(forKey: "sourcePathMappings") as? [String: String] ?? [:]
        if let mapped = mappings[expanded], let file = existingFile(mapped) { return file }
        for prefix in mappings.keys.sorted(by: { $0.count > $1.count }) where prefix.hasSuffix("/") && expanded.hasPrefix(prefix) {
            if let file = existingFile(mappings[prefix]! + expanded.dropFirst(prefix.count)) { return file }
        }
        if expanded.hasPrefix("/"), let file = existingFile(expanded) { return file }
        guard !expanded.hasPrefix("/"), let logURL else { return nil }
        var directory = logURL.deletingLastPathComponent()
        while true {
            if let file = existingFile(directory.appendingPathComponent(expanded).standardizedFileURL.path) { return file }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return nil
    }

    static func remember(loggedPath: String, localPath: String) {
        let logged = ((loggedPath as NSString).expandingTildeInPath as NSString).pathComponents
        let local = (localPath as NSString).pathComponents
        var common = 0
        while common < min(logged.count, local.count), logged[logged.count - common - 1] == local[local.count - common - 1] { common += 1 }
        // Retain a folder name in the logged prefix, so selecting a file never
        // remaps every absolute path on the machine.
        common = min(common, max(0, logged.count - (logged.first == "/" ? 2 : 1)))
        var mappings = UserDefaults.standard.dictionary(forKey: "sourcePathMappings") as? [String: String] ?? [:]
        mappings[(loggedPath as NSString).expandingTildeInPath] = localPath
        guard common > 0 else {
            UserDefaults.standard.set(mappings, forKey: "sourcePathMappings")
            return
        }
        let oldPrefix = NSString.path(withComponents: Array(logged.dropLast(common)))
        let newPrefix = NSString.path(withComponents: Array(local.dropLast(common)))
        guard !oldPrefix.isEmpty, oldPrefix != "/", !newPrefix.isEmpty else { return }
        mappings[oldPrefix + "/"] = newPrefix + "/"
        UserDefaults.standard.set(mappings, forKey: "sourcePathMappings")
    }

    private static func existingFile(_ path: String) -> URL? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue else { return nil }
        return URL(fileURLWithPath: path)
    }
}
