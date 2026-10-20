import SwiftUI

private typealias InspectorState<Value> = SwiftUI.State<Value>

struct Inspector: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        Group {
            if let row = workspace.selectedRow {
                EntryDetail(workspace: workspace, row: row).id("\(workspace.activeID?.uuidString ?? "")-\(row.id)-\(workspace.highlightRevealID)")
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "text.magnifyingglass").font(.system(size: 25)).foregroundStyle(Palette.muted)
                    Text("Select an entry to read the full error.").font(.system(size: 14, weight: .medium))
                    Text("Messages, exception chains, context and original text appear here.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(Palette.sidebar).overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
    }
}

private struct EntryDetail: View {
    @ObservedObject var workspace: Workspace
    let row: LogRow
    @InspectorState private var tab = "Overview"
    @InspectorState private var chain = 0
    @InspectorState private var applicationOnly = true
    @InspectorState private var pretty = false

    private var exception: LogException? { row.exceptions.indices.contains(chain) ? row.exceptions[chain] : nil }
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
                Picker("Entry view", selection: $tab) {
                    Text("Overview").tag("Overview")
                    Text("Stack trace").tag("Stack trace")
                    Text("Context").tag("Context")
                    Text("Raw").tag("Raw")
                }.pickerStyle(.segmented).labelsHidden().frame(width: 335)
                    .help("Overview shows the readable error and application frames. Stack trace shows frames and linked exceptions. Context shows structured data. Raw shows the original log text.")
                IconButton(symbol: workspace.active?.bookmarks.contains(row.id) == true ? "bookmark.fill" : "bookmark", help: workspace.active?.bookmarks.contains(row.id) == true ? "Remove the selected entry from bookmarks (⌘B)." : "Bookmark the selected entry for later. Use the bookmark filter to find it again (⌘B).") { workspace.toggleBookmark(row.id) }
                IconButton(symbol: "doc.on.doc", help: "Copy the selected entry’s original log text, including its context and stack trace (⇧⌘C).", action: workspace.copySelected)
            }.padding(.horizontal, 20).frame(height: 47)
            Rectangle().fill(Palette.border).frame(height: 1)
            switch tab {
            case "Stack trace": stackTrace
            case "Context":
                DetailText(row: row, rules: workspace.rules, pretty: false, contentOverride: row.context_json ?? "No structured context was found in this entry.", fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue, results: workspace.results)
            case "Raw":
                VStack(spacing: 0) {
                    HStack {
                        Text("Original log entry · \(Format.bytes(row.bytes))").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Spacer()
                        Toggle("Format JSON", isOn: $pretty).toggleStyle(.checkbox).font(.system(size: 11))
                            .help("Indent a complete JSON entry for easier reading. Copy Entry still copies the original text.")
                    }.padding(.horizontal, 20).padding(.top, 11)
                    DetailText(row: row, rules: workspace.rules, pretty: pretty, fontSize: workspace.fontSize, appearanceToken: workspace.appearance.rawValue, results: workspace.results)
                }
            default: overview
            }
            if row.truncated {
                Text("The raw view shows the first 2 MB. Highlight excerpts can include matches beyond that limit.")
                    .font(.system(size: 11)).foregroundStyle(Palette.level("WARN")).padding(12)
            }
        }.foregroundStyle(Palette.text)
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if !row.match_previews.isEmpty {
                    Text("HIGHLIGHT MATCHES").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Palette.muted)
                    ForEach(row.match_previews) { preview in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Line \(preview.line)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                            Text(workspace.highlightedText(preview.text, highlights: preview.highlights))
                                .font(.system(size: workspace.fontSize, design: .monospaced)).lineSpacing(4).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(10).background(Palette.panel.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    Text("Matching excerpts from the complete entry, including collapsed text.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Divider().padding(.vertical, 2)
                }
                Text(workspace.highlightedText(row.message)).font(.system(size: workspace.fontSize + 2, weight: .medium)).lineSpacing(5)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                if let first = row.exceptions.first {
                    Text(workspace.highlightedText(first.class_name)).font(.system(size: workspace.fontSize - 1, design: .monospaced))
                        .foregroundStyle(Palette.level(row.level)).textSelection(.enabled)
                    if let location = first.location {
                        Label { Text(workspace.highlightedText(location)) } icon: { Image(systemName: "doc.text") }.font(.system(size: workspace.fontSize - 1, design: .monospaced))
                            .foregroundStyle(Palette.muted).textSelection(.enabled)
                    }
                    if row.exceptions.count > 1 {
                        Button {
                            chain = row.exceptions.count - 1; tab = "Stack trace"
                        } label: {
                            Label("Caused by \(row.exceptions.last?.shortName ?? "another exception") · \(row.exceptions.count) linked exceptions", systemImage: "arrow.turn.down.right")
                                .font(.system(size: 12, weight: .medium))
                        }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                    }
                    let appFrames = first.frames.filter(\.application)
                    HStack {
                        Text(appFrames.isEmpty ? "STACK TRACE" : "APPLICATION FRAMES").font(.system(size: 9, weight: .semibold)).tracking(1)
                        Spacer()
                        Button("Show all \(first.frames.count) frames") { chain = 0; tab = "Stack trace" }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
                    }.foregroundStyle(Palette.muted).padding(.top, 5)
                    ForEach(Array((appFrames.isEmpty ? first.frames : appFrames).prefix(4))) { frame in
                        StackFrameView(frame: frame, workspace: workspace)
                    }
                } else if !row.preview.isEmpty {
                    Text(workspace.highlightedText(row.preview)).font(.system(size: workspace.fontSize, design: .monospaced)).lineSpacing(5).textSelection(.enabled)
                    Button("Read the complete entry") { tab = "Raw" }.buttonStyle(.plain).foregroundStyle(Palette.accent).font(.system(size: 12))
                }
                if let context = row.context_json, context != "{}" {
                    Button { tab = "Context" } label: { Label("View structured context", systemImage: "curlybraces") }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.accent)
                }
            }.padding(21)
        }
    }

    private var stackTrace: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 15) {
                if row.exceptions.count > 1 {
                    Picker("Exception", selection: $chain) {
                        ForEach(row.exceptions.indices, id: \.self) { index in
                            Text("\(index == 0 ? "Exception" : "Previous \(index)"): \(row.exceptions[index].shortName)").tag(index)
                        }
                    }.frame(maxWidth: 430)
                        .help("Choose the current exception or an earlier exception that caused it. The frames below belong to the selected exception.")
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
                        Text(workspace.highlightedText(exception.message)).font(.system(size: workspace.fontSize, weight: .medium)).lineSpacing(4).textSelection(.enabled).padding(.bottom, 7)
                    }
                    ForEach(shownFrames) { frame in StackFrameView(frame: frame, workspace: workspace) }
                    if exception == nil {
                        Text("Open Raw to read the complete entry.").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        Button("Open Raw") { tab = "Raw" }.buttonStyle(LumenButtonStyle())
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
                Text(workspace.highlightedText(frame.shortFile + (frame.line.map { ":\($0)" } ?? "")))
                    .font(.system(size: fontSize, weight: .medium, design: .monospaced)).foregroundStyle(frame.application ? Palette.accent : Palette.text)
                Text(workspace.highlightedText(frame.call)).font(.system(size: fontSize - 1, design: .monospaced)).foregroundStyle(Palette.muted).lineSpacing(3)
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(12).background(frame.application ? Palette.accent.opacity(0.055) : Palette.shade.opacity(0.025))
            .clipShape(RoundedRectangle(cornerRadius: 6)).help(frame.file)
    }
}
