import AppKit
import SwiftUI

struct LogFileNode: Identifiable {
    let url: URL
    let bytes: UInt64
    var children: [LogFileNode]?
    var id: URL { url }
    var isDirectory: Bool { children != nil }
    var fileCount: Int { children?.reduce(0) { $0 + $1.fileCount } ?? 1 }
    func matching(_ query: String) -> LogFileNode? {
        if query.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(query) { return self }
        guard let children else { return nil }
        let matches = children.compactMap { $0.matching(query) }
        return matches.isEmpty ? nil : LogFileNode(url: url, bytes: bytes, children: matches)
    }
}

struct LogFolder: Identifiable {
    let url: URL
    let files: [LogFileNode]
    var id: URL { url }
    var fileCount: Int { files.reduce(0) { $0 + $1.fileCount } }

    static func read(_ url: URL, depth: Int = 0) throws -> [LogFileNode] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var nodes: [LogFileNode] = []
        for file in urls {
            let values = try file.resourceValues(forKeys: keys)
            if values.isDirectory == true, values.isSymbolicLink != true, depth < 12 {
                let children = try read(file, depth: depth + 1)
                if !children.isEmpty { nodes.append(LogFileNode(url: file, bytes: 0, children: children)) }
            } else if values.isRegularFile == true, accepts(file) {
                nodes.append(LogFileNode(url: file, bytes: UInt64(values.fileSize ?? 0), children: nil))
            }
        }
        return nodes.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedDescending
        }
    }

    static func accepts(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "gz" { return accepts(url.deletingPathExtension()) }
        let name = url.lastPathComponent.lowercased()
        guard !["zip", "bz2", "xz", "zst"].contains(url.pathExtension.lowercased()) else { return false }
        let webLog = ["access_log", "error_log", "access.log", "error.log"].contains { name == $0 || name.hasPrefix($0 + ".") }
        return ["log", "txt", "out", "jsonl", "ndjson"].contains(url.pathExtension.lowercased()) || name.contains(".log.") || webLog
    }
}

extension Workspace {
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Browse a folder of logs"
        panel.prompt = "Open folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.openFolder(url) }
        }
    }

    func openFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard loadingFolderPaths.insert(path).inserted else { return }
        folderBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let files = try LogFolder.read(url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    let folder = LogFolder(url: url.standardizedFileURL, files: files)
                    if let index = self.folders.firstIndex(where: { $0.url == folder.url }) { self.folders[index] = folder }
                    else { self.folders.append(folder) }
                    self.expandedFolders.insert(folder.url)
                    self.loadingFolderPaths.remove(path)
                    self.folderBusy = !self.loadingFolderPaths.isEmpty
                    if files.isEmpty { self.showToast("No supported log files found in this folder") }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loadingFolderPaths.remove(path)
                    self.folderBusy = !self.loadingFolderPaths.isEmpty
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

struct FolderBrowser: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FOLDERS").font(.system(size: 9, weight: .semibold)).tracking(1.4)
                Spacer()
                if workspace.folderBusy { ProgressView().controlSize(.mini) }
                Button(action: workspace.chooseFolder) { Image(systemName: "folder.badge.plus").font(.system(size: 12)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Browse a folder and its log files (⇧⌘O). Files are indexed when you open them from the list.")
            }.foregroundStyle(Palette.muted).padding(.horizontal, 5)
            if !workspace.folders.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                    TextField("Filter filenames…", text: $workspace.folderSearch).textFieldStyle(.plain).font(.system(size: 11))
                        .help("Filter the folder list by filename. Use the main search above the log to find text inside entries.")
                    if !workspace.folderSearch.isEmpty {
                        Button { workspace.folderSearch = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help("Clear the filename filter and show all log files in these folders.")
                            .accessibilityLabel("Clear filename filter")
                    }
                }.font(.system(size: 10)).padding(10)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        ForEach(workspace.folders) { folder in
                            DisclosureGroup(isExpanded: Binding(get: { workspace.expandedFolders.contains(folder.url) }, set: { expanded in
                                if expanded { workspace.expandedFolders.insert(folder.url) } else { workspace.expandedFolders.remove(folder.url) }
                            })) {
                                OutlineGroup(folder.files.compactMap { $0.matching(workspace.folderSearch) }, children: \.children) { node in
                                    HStack(spacing: 7) {
                                        Image(systemName: node.isDirectory ? "folder" : "doc.text").foregroundStyle(node.url == workspace.active?.url ? Palette.accent : Palette.muted)
                                        Text(node.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 2)
                                        if !node.isDirectory { Text(Format.bytes(node.bytes)).font(.system(size: 9)).foregroundStyle(Palette.muted) }
                                    }.font(.system(size: 11)).padding(.vertical, 7).padding(.horizontal, 5)
                                        .background(node.url == workspace.active?.url ? Palette.accent.opacity(0.09) : Color.clear)
                                        .clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                                        .onTapGesture { if !node.isDirectory { workspace.open(node.url) } }
                                        .help(node.isDirectory ? "Expand this folder to browse its log files: \(node.url.path)" : "Open \(node.url.lastPathComponent) in Lumen (\(Format.bytes(node.bytes))).\n\(node.url.path)").id(node.url)
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder.fill").foregroundStyle(Palette.accent)
                                    Text(folder.url.lastPathComponent).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text("\(folder.fileCount)").font(.system(size: 9)).foregroundStyle(Palette.muted)
                                    Button { workspace.openFolder(folder.url) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                                        .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Rescan this folder for added or removed log files. Use Reload above the log to refresh an open file’s contents.")
                                }
                            }.contextMenu {
                                Button("Refresh folder") { workspace.openFolder(folder.url) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                                Button("Remove folder") { workspace.folders.removeAll { $0.id == folder.id } }
                            }
                        }
                    }.padding(3)
                }.frame(height: 220)
                    .onChange(of: workspace.activeID, initial: true) {
                        DispatchQueue.main.async {
                            if let url = workspace.active?.url { proxy.scrollTo(url, anchor: .center) }
                        }
                    }
                    .onChange(of: workspace.folderBusy) {
                        DispatchQueue.main.async {
                            if !workspace.folderBusy, let url = workspace.active?.url { proxy.scrollTo(url, anchor: .center) }
                        }
                    }
                }
            } else {
                Button(action: workspace.chooseFolder) { Label("Browse a folder of logs", systemImage: "folder") }
                    .buttonStyle(.bordered)
            }
        }.padding(.horizontal, 16).padding(.top, 22)
    }
}
