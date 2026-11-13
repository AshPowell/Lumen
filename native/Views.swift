import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Use the property wrapper explicitly: standalone Command Line Tools do not
// currently ship the SwiftUIMacros plug-in used by the SDK's new State macro.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    var label: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12))
                if let label { Text(label).font(.system(size: 11, weight: .medium)) }
            }.frame(minWidth: 28, minHeight: 28).padding(.horizontal, label == nil ? 0 : 5).contentShape(Rectangle())
        }
            .buttonStyle(.borderless).foregroundStyle(active ? Palette.accent : .primary)
            .background(active ? Palette.accent.opacity(0.12) : Color.clear, in: Capsule())
            .help(help).accessibilityLabel(label ?? help).accessibilityHint(help)
    }
}

// Keep the sidebar fixed and let the log split view own pane sizing. Hosting
// controllers must not feed the log table's height into the window's minimum size.
struct RootView: View {
    @ObservedObject var workspace: Workspace
    @ViewState private var dragging = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Sidebar(workspace: workspace)
                    .frame(width: 282)
                    .background {
                        // Keep the glass behind the title bar while the controls
                        // remain inside the window's safe area.
                        Color.clear
                            .glassEffect(.regular, in: Rectangle())
                            .ignoresSafeArea(.container, edges: .top)
                    }
                WorkspaceContent(workspace: workspace)
            }
            StatusBar(workspace: workspace)
        }
        .tint(Palette.accent)
        .preferredColorScheme(workspace.appearance.colourScheme)
        .frame(minWidth: 1040, minHeight: 650)
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8]))
                    .padding(8).background(Palette.accent.opacity(0.06)).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = workspace.toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12)).padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect().padding(.bottom, 40)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dragging) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { workspace.open(url) } }
                }
            }
            return true
        }
    }
}

private struct WorkspaceContent: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        Group {
            if workspace.active != nil { LogWorkspace(workspace: workspace) }
            else { Welcome(workspace: workspace) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background).tint(Palette.accent)
        .preferredColorScheme(workspace.appearance.colourScheme)
    }
}

struct Sidebar: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Palette.accent).frame(width: 32, height: 32)
                    Image(systemName: "waveform.path").font(.system(size: 19, weight: .medium)).foregroundStyle(Palette.background)
                }
                Text("lumen").font(.system(size: 22, weight: .semibold, design: .rounded)).tracking(-0.7)
                Spacer()
                Text("LOG VIEWER").font(.system(size: 8, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 24)

            Button(action: workspace.chooseFile) {
                HStack { Image(systemName: "plus"); Text("Open log file"); Spacer(); Text("⌘O") }
            }.buttonStyle(.bordered).padding(.horizontal, 16).help("Open one or more log files from your Mac (⌘O). To browse a whole folder, use the folder button below or ⇧⌘O.")

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sectionLabel("WORKSPACE", trailing: "\(workspace.documents.count)").padding(.top, 26)
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(workspace.documents) { document in
                                HStack(spacing: 0) {
                                    Button { workspace.activate(document.id) } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(workspace.activeID == document.id ? Palette.accent : .secondary)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(document.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                                Text("\(Format.bytes(document.results.summary.bytes)) · \(Format.count(document.results.summary.total)) entries")
                                                    .font(.system(size: 9)).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                        }.padding(.leading, 12).padding(.vertical, 11)
                                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityLabel("Show \(document.name)")
                                    Button { workspace.close(document.id) } label: {
                                        Image(systemName: "xmark").font(.system(size: 10))
                                            .frame(width: 32, height: 32).contentShape(Rectangle())
                                    }
                                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Close \(document.name) in Lumen. The file stays on disk; ⌘W closes the active log.")
                                        .accessibilityLabel("Close \(document.name)")
                                }
                                .padding(.trailing, 6)
                                .background(workspace.activeID == document.id ? Palette.accent.opacity(0.07) : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .leading) {
                                    if workspace.activeID == document.id { Capsule().fill(Palette.accent).frame(width: 2, height: 23) }
                                }
                                .contentShape(Rectangle())
                                .contextMenu {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([document.url]) }
                                    Button("Copy path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(document.url.path, forType: .string) }
                                    Button("Close file") { workspace.close(document.id) }
                                }
                            }
                            if workspace.documents.isEmpty {
                                Text("Your open files appear here.").font(.system(size: 11)).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            }
                        }.padding(.horizontal, 10)
                    }.frame(height: min(190, max(54, CGFloat(workspace.documents.count) * 64)))

                    FolderBrowser(workspace: workspace)

                    HStack {
                        Text("HIGHLIGHTS").font(.system(size: 9, weight: .semibold)).tracking(1.4)
                        Spacer()
                        Button { workspace.addRule() } label: { Label("Add term", systemImage: "plus").font(.system(size: 10, weight: .medium)).frame(minHeight: 28).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help("Add another word or phrase to highlight in its own colour (⇧⌘H). Repeat for as many terms as you need.")
                    }.foregroundStyle(.secondary).padding(.horizontal, 21).padding(.top, 25).padding(.bottom, 14)

                    Text("Colour words and phrases in the log. Add one term per row for a different colour.")
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 21).padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach($workspace.rules) { $rule in
                            RuleEditor(rule: $rule, count: ruleCount(rule.id), onChange: workspace.updateRules) {
                                let id = rule.id
                                workspace.rules.removeAll { $0.id == id }; workspace.updateRules()
                            }
                        }
                        if workspace.rules.isEmpty {
                            VStack(alignment: .leading, spacing: 9) {
                                Text("Highlight several terms together.").font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                                Text("Add a term such as timeout, then another such as SQLSTATE. Both stay highlighted throughout the log.")
                                    .font(.system(size: 11)).lineSpacing(4).foregroundStyle(.secondary)
                                Button("Add first term") { workspace.addRule() }.buttonStyle(.bordered).help("Create a coloured highlight term. Add another row for each additional word or phrase.")
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.horizontal, 16)

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Only show highlighted entries", isOn: $workspace.onlyMatches)
                            .toggleStyle(.checkbox).font(.system(size: 10)).onChange(of: workspace.onlyMatches) { workspace.scheduleQuery() }
                            .help("Show only entries matching your enabled highlight terms. Turn this off to keep surrounding entries visible with the matches coloured.")
                        if workspace.onlyMatches {
                            Picker("Match", selection: $workspace.matchAll) {
                                Text("Any term").tag(false); Text("All terms").tag(true)
                            }.pickerStyle(.segmented).labelsHidden().onChange(of: workspace.matchAll) { workspace.scheduleQuery() }
                                .help("Any term includes entries containing at least one enabled term. All terms requires every enabled term somewhere in the same entry, including its stack trace.")
                        }
                    }.padding(20)
                }
            }
            Rectangle().fill(Palette.border).frame(height: 1)
            Picker("Appearance", selection: $workspace.appearance) {
                ForEach(AppAppearance.allCases) { mode in Text(mode.name).tag(mode) }
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 14)
                .help("System follows your Mac’s appearance. Light and Dark keep Lumen in that mode; your choice is saved.")
            HStack(spacing: 7) {
                Circle().fill(Palette.accent).frame(width: 5, height: 5)
                Text("Local files. All yours.").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "lock").font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(20)
        }.tint(Palette.accent)
            .preferredColorScheme(workspace.appearance.colourScheme)
    }

    private func sectionLabel(_ text: String, trailing: String) -> some View {
        HStack { Text(text).tracking(1.4); Spacer(); Text(trailing).monospacedDigit() }
            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 21).padding(.bottom, 12)
    }
    private func ruleCount(_ id: UUID) -> Int {
        guard let at = workspace.rules.firstIndex(where: { $0.id == id }), let counts = workspace.summary?.rule_counts, at < counts.count else { return 0 }
        return counts[at]
    }
}

struct RuleEditor: View {
    @Binding var rule: HighlightRule
    let count: Int
    let onChange: () -> Void
    let remove: () -> Void
    @FocusState private var editing: Bool
    var colour: Color { Color(nsColor: Palette.highlights[rule.colour % Palette.highlights.count]) }
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                Button { rule.enabled.toggle(); onChange() } label: {
                    Image(systemName: rule.enabled ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14)).foregroundStyle(rule.enabled ? colour : Palette.muted)
                        .frame(width: 24, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(rule.enabled ? "Disable this term temporarily. Its colour and text are kept." : "Enable this term to highlight its matches again.")
                    .accessibilityLabel(rule.enabled ? "Disable highlight term" : "Enable highlight term")
                TextField("Word or phrase…", text: $rule.text)
                    .textFieldStyle(.plain).font(.system(size: 11, design: .monospaced))
                    .focused($editing).onAppear { if rule.text.isEmpty { editing = true } }
                    .onChange(of: rule.text) { onChange() }
                    .help("Enter one word or phrase for this colour. Spaces match the complete phrase. Use Add term for another colour.")
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Remove this highlight term and its colour from the log.")
                    .accessibilityLabel("Remove highlight term")
            }
            HStack(spacing: 5) {
                Button { rule.regex.toggle(); onChange() } label: {
                    Text("Regex").font(.system(size: 9, weight: .medium)).frame(width: 38, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(rule.regex ? colour : Palette.muted)
                    .background(rule.regex ? colour.opacity(0.13) : Palette.shade.opacity(0.025)).clipShape(RoundedRectangle(cornerRadius: 3))
                    .help(rule.regex ? "Regular expressions are on for this term. timeout|refused matches either word. Click to match the text literally." : "Treat this term as a regular expression, for example timeout|refused to match either word in the same colour.")
                Button { rule.caseSensitive.toggle(); onChange() } label: {
                    Text("Case").font(.system(size: 9, weight: .medium)).frame(width: 33, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(rule.caseSensitive ? colour : Palette.muted)
                    .background(rule.caseSensitive ? colour.opacity(0.13) : Palette.shade.opacity(0.025)).clipShape(RoundedRectangle(cornerRadius: 3))
                    .help(rule.caseSensitive ? "Case-sensitive matching is on: Error and error differ. Click to ignore capitals." : "Matching ignores capitals. Click to require the same upper- and lower-case letters.")
                Menu {
                    ForEach(0..<Palette.highlights.count, id: \.self) { index in
                        Button(["Amber", "Blue", "Lilac", "Green", "Coral", "Violet"][index]) { rule.colour = index; onChange() }
                    }
                } label: { Label("Colour", systemImage: "paintpalette").font(.system(size: 10)) }
                    .menuStyle(.borderlessButton).fixedSize().foregroundStyle(Palette.muted).help("Choose the colour used for this term throughout the log and entry details.")
                Spacer()
                Text("\(Format.count(count))").font(.system(size: 10, design: .monospaced)).foregroundStyle(colour.opacity(0.8))
                    .help("\(Format.count(count)) entries contain this term within the current search, date and level filters. An entry can contain several occurrences.")
            }
        }.padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(colour.opacity(rule.enabled ? 0.2 : 0.04)))
            .opacity(rule.enabled ? 1 : 0.5)
    }
}

private struct EntrySplit: NSViewControllerRepresentable {
    @ObservedObject var workspace: Workspace
    let allocatedSize: CGSize

    func makeNSViewController(context: Context) -> EntrySplitController {
        EntrySplitController(workspace: workspace, allocatedSize: allocatedSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: EntrySplitController, context: Context) -> CGSize? { allocatedSize }

    func updateNSViewController(_ controller: EntrySplitController, context: Context) {
        controller.setAllocatedSize(allocatedSize)
        let visible = workspace.inspectorVisible
        DispatchQueue.main.async { [weak controller] in
            if workspace.inspectorVisible == visible { controller?.setDetailsVisible(visible) }
        }
    }
}

private final class EntrySplitController: NSSplitViewController {
    private let workspace: Workspace
    private var detailsItem: NSSplitViewItem!
    private var positioned = false
    private var allocatedSize: CGSize
    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?

    init(workspace: Workspace, allocatedSize: CGSize) {
        self.workspace = workspace
        self.allocatedSize = allocatedSize
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.isVertical = false
        splitView.dividerStyle = .thin
        let logs = NSHostingController(rootView: LogEntryList(workspace: workspace))
        let details = NSHostingController(rootView: Inspector(workspace: workspace))
        // The split view owns the pane sizes. Entry content must not move its divider.
        logs.sizingOptions = []
        details.sizingOptions = []
        let logsItem = NSSplitViewItem(viewController: logs)
        logsItem.minimumThickness = 160
        logsItem.holdingPriority = .defaultLow
        detailsItem = NSSplitViewItem(viewController: details)
        detailsItem.minimumThickness = 210
        detailsItem.maximumThickness = 650
        detailsItem.holdingPriority = NSLayoutConstraint.Priority(rawValue: logsItem.holdingPriority.rawValue + 1)
        detailsItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        addSplitViewItem(logsItem)
        addSplitViewItem(detailsItem)
        // Keep pane resizing inside the region assigned by SwiftUI. The default
        // split-view edges must outrank the details holding size, allowing native
        // divider tracking to resize the panes without moving the header.
        widthConstraint = view.widthAnchor.constraint(equalToConstant: allocatedSize.width)
        heightConstraint = view.heightAnchor.constraint(equalToConstant: allocatedSize.height)
        setAllocatedSize(allocatedSize)
        setDetailsVisible(workspace.inspectorVisible)
    }

    func setAllocatedSize(_ size: CGSize) {
        allocatedSize = size
        guard size.width > 0, size.height > 0 else { return }
        if widthConstraint?.constant != size.width { widthConstraint?.constant = size.width }
        if heightConstraint?.constant != size.height { heightConstraint?.constant = size.height }
        widthConstraint?.isActive = true
        heightConstraint?.isActive = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !positioned, !detailsItem.isCollapsed, splitView.bounds.height > 370 {
            positioned = true
            splitView.setPosition(max(160, splitView.bounds.height - 310 - splitView.dividerThickness), ofDividerAt: 0)
        }
    }

    func setDetailsVisible(_ visible: Bool) {
        loadViewIfNeeded()
        if detailsItem.isCollapsed == visible { detailsItem.isCollapsed = !visible }
    }
}

private struct LogEntryList: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("LINE").frame(width: LogColumns.lineRight, alignment: .trailing)
                Spacer().frame(width: LogColumns.timeX - LogColumns.lineRight)
                Text("DATE & TIME").frame(width: LogColumns.levelX - LogColumns.timeX, alignment: .leading)
                Text("LEVEL").frame(width: LogColumns.levelWidth, alignment: .center)
                Spacer().frame(width: LogColumns.messageX - LogColumns.levelX - LogColumns.levelWidth)
                Text("MESSAGE").frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Toggle("Merge same second", isOn: Binding(get: { workspace.mergeSameTime }, set: workspace.setMergeSameTime))
                        .toggleStyle(.checkbox)
                        .help("Merge all entries within the same second into one row, ignoring milliseconds. Open its count badge or double-click to read all entries together, with each exact time and millisecond difference from the first entry. Entries without recognised timestamps stay separate. Your choice is saved.")
                    if !workspace.mergeSameTime {
                        Button("Group all") { workspace.setAllGroups(expanded: false) }
                            .disabled(workspace.summary.map { $0.groups == $0.collapsed_groups } ?? true)
                            .help("Group identical entries at the same date and time into one row with a count badge. Milliseconds, message, level, context and stack trace must match. Entries without a recognised timestamp stay separate.")
                        Button("Expand all") { workspace.setAllGroups(expanded: true) }
                            .disabled(workspace.summary?.collapsed_groups == 0 || workspace.summary == nil)
                            .help("Show each group’s occurrences together beneath its header, with their original timestamps. Click the count badge again to collapse a group.")
                    }
                }.buttonStyle(.borderless).font(.system(size: 10, weight: .medium)).tracking(0).padding(.trailing, 16)
                Button { workspace.expanded.removeAll() } label: { Image(systemName: "rectangle.compress.vertical") }
                    .buttonStyle(.plain).help("Collapse every expanded stack-trace preview in the list. The entry-details pane stays open.").padding(.trailing, 16)
            }.font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(0.8)
                .foregroundStyle(Palette.muted).frame(height: 32).background(Palette.shade.opacity(0.018))
            ZStack {
                LogTable(workspace: workspace)
                if workspace.summary?.visible == 0 {
                    VStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal.decrease.circle").font(.system(size: 30)).foregroundStyle(Palette.muted)
                        Text("No matching entries").font(.system(size: 15, weight: .medium))
                        Text("Try another search or widen your filters.").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Button("Clear filters") { workspace.resetFilters() }.buttonStyle(.bordered)
                    }
                }
            }
            HStack {
                Text("\(Format.count(workspace.summary?.filtered ?? 0)) of \(Format.count(workspace.summary?.total ?? 0)) entries")
                if let summary = workspace.summary, summary.visible < summary.filtered {
                    Text("· \(Format.count(summary.visible)) rows")
                }
                if workspace.autoScroll {
                    IconButton(symbol: "arrow.down.to.line", help: "Auto-scroll is on. Clicking an entry or scrolling up holds your reading position while live updates continue. You can also turn it off here (⇧⌘A).", active: true, label: "Auto-scroll") { workspace.autoScroll = false }
                } else {
                    Button(action: workspace.jumpToLive) { Label("Jump to live", systemImage: "arrow.down.to.line") }
                        .buttonStyle(.borderedProminent)
                        .help("Return to the newest entry matching your filters and resume auto-scroll. Live updates are resumed if paused (⇧⌘J).")
                    Text(workspace.follow ? "Live updates continue" : "Live updates paused").font(.system(size: 10))
                }
                Spacer()
                Text("\(Format.count(workspace.summary?.matches.count ?? 0)) matches")
                IconButton(symbol: "chevron.up", help: "Select the previous entry matching your main search or highlight terms (⇧⌘G). Wraps to the last match at the start.") { workspace.jumpMatch(backwards: true) }
                IconButton(symbol: "chevron.down", help: "Select the next entry matching your main search or highlight terms (⌘G). Wraps to the first match at the end.") { workspace.jumpMatch() }
            }.font(.system(size: 10)).foregroundStyle(Palette.muted).padding(.leading, 18).padding(.trailing, 7)
                .frame(height: 35).background(Palette.shade.opacity(0.018))
        }.frame(maxWidth: .infinity).frame(minHeight: 160, maxHeight: .infinity)
    }
}

struct LogWorkspace: View {
    @ObservedObject var workspace: Workspace
    @FocusState private var searchFocused: Bool
    @ViewState private var datePopover = false
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(workspace.active?.name ?? "").font(.system(size: 19, weight: .semibold)).tracking(-0.5)
                                .lineLimit(1).truncationMode(.middle)
                            Text(workspace.summary?.format ?? "UTF-8").font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Palette.muted).padding(.horizontal, 5).padding(.vertical, 3)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Palette.border))
                            HStack(spacing: 4) {
                                Circle().fill(workspace.follow ? (workspace.waitingForLiveFile ? Palette.level("WARN") : Palette.accent) : Palette.muted)
                                    .frame(width: 5, height: 5)
                                Text(workspace.follow ? (workspace.waitingForLiveFile ? "Waiting for file" : "Live") : "Paused")
                                    .font(.system(size: 10, weight: .medium))
                            }.foregroundStyle(Palette.muted)
                                .help(workspace.follow ? "Live updates are on. New entries use your current search, filters and highlight colours. After rotation, Lumen waits for a new file at the same path." : "Live updates are paused. Resume to catch up with entries written while you were reading.")
                        }
                        Text(workspace.active?.url.deletingLastPathComponent().path ?? "")
                            .font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        IconButton(symbol: "textformat.size.smaller", help: "Make text in the log and entry details smaller. Current size: \(Int(workspace.fontSize)) points; minimum 11.") { workspace.fontSize = max(11, workspace.fontSize - 1) }
                        IconButton(symbol: "textformat.size.larger", help: "Make text in the log and entry details larger. Current size: \(Int(workspace.fontSize)) points; maximum 19.") { workspace.fontSize = min(19, workspace.fontSize + 1) }
                        IconButton(symbol: "text.word.spacing", help: workspace.wrapMessages ? "Messages wrap onto multiple lines. Click to switch to compact, single-line rows." : "Wrap long messages onto multiple lines so more of each error is visible.", active: workspace.wrapMessages, label: "Wrap") { workspace.wrapMessages.toggle() }
                        Button(action: workspace.toggleLiveUpdates) {
                            Label(workspace.follow ? "Pause" : "Resume", systemImage: workspace.follow ? "pause.fill" : "play.fill")
                        }.buttonStyle(.borderless).font(.system(size: 11, weight: .medium)).padding(.horizontal, 5)
                            .help(workspace.follow ? "Pause automatic updates and scrolling so you can inspect the log. The file continues recording normally (⇧⌘L)." : "Resume live updates and catch up with everything written while paused. Auto-scroll moves to the latest visible entry when enabled (⇧⌘L).")
                        IconButton(symbol: "arrow.clockwise", help: "Reload the active file from disk and update its entries and filters (⌘R).", action: workspace.refresh)
                        IconButton(symbol: "square.and.arrow.up", help: "Save the entries visible under the current filters to a new log file (⇧⌘E).", label: "Export", action: workspace.exportVisible)
                        Rectangle().fill(Palette.border).frame(width: 1, height: 22)
                        IconButton(symbol: "rectangle.bottomthird.inset.filled", help: workspace.inspectorVisible ? "Hide the entry-details pane below the log (⌥⌘I). Double-click an entry to inspect it in a separate window." : "Show the entry-details pane for the selected message, stack trace, context and raw text (⌥⌘I). Double-click an entry to open a larger, separate window.", active: workspace.inspectorVisible, label: "Details") { workspace.inspectorVisible.toggle() }
                    }.fixedSize().padding(6).glassEffect(in: .rect(cornerRadius: 18))
                }.padding(.horizontal, 25).padding(.top, 20).padding(.bottom, 20)

                HStack(spacing: 10) {
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                        TextField("Search to filter entries…", text: $workspace.search).textFieldStyle(.plain)
                            .font(.system(size: 12)).focused($searchFocused)
                            .onChange(of: workspace.search) { workspace.scheduleQuery() }
                            .onSubmit { workspace.jumpMatch() }
                            .help("Filter entries by their text, including stack traces (⌘F). Add independent coloured terms in the Highlights sidebar; clearing this search keeps those highlights.")
                        if !workspace.search.isEmpty {
                            Button { workspace.search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                                .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Clear the main search filter. Your sidebar highlight terms are kept.")
                                .accessibilityLabel("Clear search")
                        }
                        searchToggle(".*", active: workspace.searchRegex) { workspace.searchRegex.toggle(); workspace.scheduleQuery() }
                        searchToggle("Aa", active: workspace.searchCaseSensitive) { workspace.searchCaseSensitive.toggle(); workspace.scheduleQuery() }
                        Text("⌘F").font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }.padding(.horizontal, 14).frame(height: 38)
                        .background(Palette.shade.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(searchFocused ? Palette.accent.opacity(0.6) : Palette.border))
                    Button { datePopover.toggle() } label: {
                        Label(workspace.dateEnabled ? "Date range" : "All time", systemImage: "calendar")
                    }.buttonStyle(.bordered).help("Choose a start and end date/time in your Mac’s timezone. Entries without a recognised timestamp are excluded while the date filter is on.")
                        .popover(isPresented: $datePopover) { DateFilter(workspace: workspace).padding(22).frame(width: 360) }
                    IconButton(symbol: "bookmark", help: workspace.bookmarksOnly ? "Showing bookmarked entries only. Click to include all entries again." : "Show only entries you have bookmarked. Use the bookmark icon on a row or ⌘B to save an entry.", active: workspace.bookmarksOnly) {
                        workspace.bookmarksOnly.toggle(); workspace.scheduleQuery()
                    }
                }.padding(.horizontal, 25).padding(.bottom, 17)
                .onChange(of: workspace.searchFocused) { _, focused in if focused { searchFocused = true; workspace.searchFocused = false } }

                HStack(spacing: 7) {
                    Text("LEVEL").font(.system(size: 8, weight: .semibold)).tracking(1).foregroundStyle(Palette.muted).padding(.trailing, 5)
                    levelChip("All", index: nil)
                    ForEach(Array(["TRACE", "DEBUG", "INFO", "NOTICE", "WARN", "ERROR", "FATAL"].enumerated()), id: \.offset) { index, level in
                        levelChip(level, index: index)
                    }
                    Spacer(minLength: 0)
                    IconButton(symbol: "chart.bar.xaxis", help: workspace.timelineVisible ? "Hide the timeline chart to give the log more space (⇧⌘T). Your date filter stays active." : "Show the timeline chart (⇧⌘T).", active: workspace.timelineVisible, label: "Timeline") { workspace.timelineVisible.toggle() }
                    IconButton(symbol: "sidebar.right", help: workspace.minimapVisible ? "Hide the log minimap (⇧⌘M)." : "Show the draggable log minimap with search and highlight positions (⇧⌘M).", active: workspace.minimapVisible, label: "Minimap") { workspace.minimapVisible.toggle() }
                    if !workspace.selectedLevels.isEmpty || workspace.dateEnabled || workspace.bookmarksOnly {
                        Button("Reset") { workspace.resetFilters() }.font(.system(size: 10)).buttonStyle(.plain).foregroundStyle(Palette.muted)
                    }
                }.padding(.horizontal, 25).padding(.bottom, 19)

                if workspace.timelineVisible, let summary = workspace.timelineSummary, summary.from != nil {
                    Timeline(summary: summary, selection: workspace.timelineSelection) { bin in
                        guard let interval = summary.timelineInterval(for: bin) else { return }
                        workspace.from = interval.start
                        workspace.to = interval.end
                        workspace.dateEnabled = true; workspace.scheduleQuery()
                    }.padding(.horizontal, 25).padding(.bottom, 17)
                }
                if let error = workspace.error {
                    HStack {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.level("ERROR"))
                        Text(error).font(.system(size: 11)).lineLimit(3).textSelection(.enabled)
                        Spacer()
                        IconButton(symbol: "xmark", help: "Dismiss error") { workspace.error = nil }
                    }.padding(.horizontal, 18).padding(.vertical, 8).background(Palette.level("ERROR").opacity(0.06))
                }
                Rectangle().fill(Palette.border).frame(height: 1)
            }.fixedSize(horizontal: false, vertical: true).background(.bar)
            GeometryReader { geometry in
                EntrySplit(workspace: workspace, allocatedSize: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
                .frame(minHeight: workspace.inspectorVisible ? 371 : 160, maxHeight: .infinity)
                .clipped()
        }
    }

    private func searchToggle(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text == ".*" ? "Regex" : "Case").font(.system(size: 10, weight: .medium)).frame(width: 40, height: 23).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(active ? Palette.accent : Palette.muted)
            .background(active ? Palette.accent.opacity(0.1) : .clear).clipShape(RoundedRectangle(cornerRadius: 3))
            .help(text == ".*" ? (active ? "Regex search is on. Patterns such as timeout|refused match either word. Click for literal-text search." : "Enable regular expressions for this search, for example timeout|refused to match either word.") : (active ? "Case-sensitive search is on: Error and error differ. Click to ignore capitals." : "Search currently ignores capitals. Click to require the same upper- and lower-case letters."))
            .accessibilityLabel(text == ".*" ? "Regular expression search" : "Case-sensitive search").accessibilityValue(active ? "On" : "Off")
    }

    private func levelChip(_ level: String, index: Int?) -> some View {
        let selected = index == nil ? workspace.selectedLevels.isEmpty : workspace.selectedLevels.contains(level)
        let colour = index == nil ? Palette.text : Palette.level(level)
        return Button {
            if index == nil { workspace.selectedLevels.removeAll() }
            else if selected { workspace.selectedLevels.remove(level) } else { workspace.selectedLevels.insert(level) }
            workspace.scheduleQuery()
        } label: {
            HStack(spacing: 5) {
                if index != nil { Circle().fill(colour).frame(width: 4, height: 4) }
                Text(level == "All" ? "All levels" : level == "FATAL" ? "Critical+" : level.capitalized)
                if let index, let summary = workspace.summary, summary.levels[index] > 0 {
                    Text(Format.count(summary.levels[index])).monospacedDigit()
                }
            }.font(.system(size: 9, weight: .medium)).padding(.horizontal, 9).padding(.vertical, 5)
                .foregroundStyle(selected ? colour : Palette.muted)
                .background(selected ? colour.opacity(0.08) : .clear).clipShape(Capsule())
                .overlay(Capsule().strokeBorder(selected ? colour.opacity(0.2) : Palette.border))
                .contentShape(Capsule())
        }.buttonStyle(.plain).help(index == nil ? "Show all log levels, including unclassified text. Other filters stay active." : (selected ? "Remove \(level == "FATAL" ? "critical, fatal, alert and emergency entries" : level.lowercased() + " entries") from the selected level filters." : "Include \(level == "FATAL" ? "critical, fatal, alert and emergency entries" : level.lowercased() + " entries") in the selected level filters. You can select several levels."))
    }
}

struct Timeline: View {
    let summary: LogSummary
    var selection: DateInterval? = nil
    let select: (Int) -> Void
    @ViewState private var hoveredBin: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let maximum = max(1, summary.bins.map(\.count).max() ?? 1)
        VStack(spacing: 7) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(summary.bins.enumerated()), id: \.offset) { at, bin in
                    let hovered = hoveredBin == at
                    let selected = summary.isTimelineBinSelected(at, selection: selection)
                    let colour = bin.errors > 0 ? Palette.level("ERROR") : Palette.accent
                    let height = max(2, CGFloat(bin.count) / CGFloat(maximum) * 34)
                    let time = timeLabel(for: at)
                    let counts = countLabel(for: at)
                    Button { select(at) } label: {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(colour.opacity(hovered || selected ? 0.95 : bin.errors > 0 ? 0.7 : 0.28))
                            .frame(height: height)
                            .scaleEffect(x: hovered && !reduceMotion ? 1.12 : 1,
                                         y: hovered && !reduceMotion ? (height + 3) / height : 1, anchor: .bottom)
                            .shadow(color: colour.opacity(hovered ? 0.2 : 0), radius: hovered ? 2 : 0, y: -1)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                            .frame(maxWidth: .infinity).frame(height: 40, alignment: .bottom)
                            .background(Palette.accent.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? Palette.accent.opacity(0.85) : .clear, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).frame(maxWidth: .infinity)
                    .onHover { inside in if inside { hoveredBin = at } }
                    .help("\(time)\n\(counts)\n\(selected ? "Selected time window. Click another bar to change the filter." : "Click to filter this time window.")")
                    .accessibilityLabel("Timeline: \(time)")
                    .accessibilityValue(selected ? "\(counts), selected" : counts)
                    .accessibilityHint("Filter entries to this time window.")
                }
            }.frame(height: 40).contentShape(Rectangle())
                .onHover { inside in if !inside { hoveredBin = nil } }
            HStack(spacing: 12) {
                Text(summary.from.map { Format.shortDate.string(from: Date(milliseconds: $0)) } ?? "")
                    .fixedSize()
                Group {
                    if let hoveredBin, summary.bins.indices.contains(hoveredBin) {
                        Text("\(timeLabel(for: hoveredBin)) · \(countLabel(for: hoveredBin))")
                            .foregroundStyle(Palette.text).font(.system(size: 9, design: .monospaced))
                    } else if let selection {
                        Text("Selected · \(Format.timelineInterval.string(from: selection.start, to: selection.end))")
                            .foregroundStyle(Palette.accent).font(.system(size: 9, design: .monospaced))
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(Palette.level("ERROR")).frame(width: 4, height: 4)
                            Text("Errors · Hover for time details")
                        }
                    }
                }.frame(minWidth: 0, maxWidth: .infinity).lineLimit(1).truncationMode(.middle)
                Text(summary.to.map { Format.shortDate.string(from: Date(milliseconds: $0)) } ?? "")
                    .fixedSize()
            }.font(.system(size: 8, design: .monospaced)).foregroundStyle(Palette.muted.opacity(0.8)).frame(height: 12)
        }
        .onChange(of: summary.path) { _, _ in hoveredBin = nil }
    }

    private func timeLabel(for index: Int) -> String {
        guard let interval = summary.timelineInterval(for: index) else { return "Time unavailable" }
        return Format.timelineInterval.string(from: interval.start, to: interval.end)
    }

    private func countLabel(for index: Int) -> String {
        let bin = summary.bins[index]
        return "\(Format.count(bin.count)) \(bin.count == 1 ? "entry" : "entries") · \(Format.count(bin.errors)) \(bin.errors == 1 ? "error" : "errors")"
    }
}

struct DateFilter: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Date & time range").font(.system(size: 15, weight: .semibold))
            Text("Times use your Mac’s timezone. Entries without a recognised date are excluded when filtering.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            DatePicker("From", selection: $workspace.from, displayedComponents: [.date, .hourAndMinute])
            DatePicker("To", selection: $workspace.to, displayedComponents: [.date, .hourAndMinute])
            if workspace.from > workspace.to { Text("The start must be before the end.").font(.system(size: 11)).foregroundStyle(Palette.level("ERROR")) }
            HStack {
                Button("All time") { workspace.dateEnabled = false; workspace.scheduleQuery() }.buttonStyle(.bordered)
                Spacer()
                Button("Apply range") { workspace.dateEnabled = true; workspace.scheduleQuery() }
                    .buttonStyle(.borderedProminent).disabled(workspace.from > workspace.to)
            }
        }.foregroundStyle(Palette.text).preferredColorScheme(workspace.appearance.colourScheme)
    }
}

struct Welcome: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            HStack(spacing: 8) {
                Capsule().fill(Palette.accent).frame(width: 20, height: 2)
                Text("A CLEARER VIEW").font(.system(size: 9, weight: .medium)).tracking(2).foregroundStyle(Palette.accent)
            }.padding(.bottom, 23)
            Text("Find the signal.").font(.system(size: 45, weight: .medium, design: .rounded)).tracking(-2).padding(.bottom, 17)
            Text("Big logs. Small details. One clear picture.")
                .font(.system(size: 15)).foregroundStyle(Palette.muted).padding(.bottom, 9)
            Text("Open a log, follow a few clues, and make sense of what happened.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.bottom, 29)
            HStack(spacing: 12) {
                Button(action: workspace.chooseFile) { Label("Open log file", systemImage: "folder") }.buttonStyle(.borderedProminent)
                Button("Open folder", action: workspace.chooseFolder).buttonStyle(.bordered)
                Button("Explore a sample", action: workspace.openDemo).buttonStyle(.bordered)
            }
            Text("or drop your files anywhere · ⌘O").font(.system(size: 10)).foregroundStyle(Palette.muted.opacity(0.65)).padding(.top, 15)
            if let error = workspace.error {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.level("ERROR")).padding(.top, 20).textSelection(.enabled)
            }
            if !workspace.recentPaths.isEmpty {
                Text("RECENT FILES").font(.system(size: 8, weight: .semibold)).tracking(1.5).foregroundStyle(Palette.muted).padding(.top, 48).padding(.bottom, 16)
                ForEach(Array(workspace.recentPaths.prefix(3)), id: \.self) { path in
                    Button { workspace.open(URL(fileURLWithPath: path)) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text").foregroundStyle(Palette.accent.opacity(0.7))
                            Text(URL(fileURLWithPath: path).lastPathComponent).font(.system(size: 11))
                            Text(URL(fileURLWithPath: path).deletingLastPathComponent().path).font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Image(systemName: "arrow.up.left").font(.system(size: 9)).foregroundStyle(Palette.muted)
                        }.padding(.vertical, 9).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth: 480)
                }
            }
            Spacer()
            HStack(spacing: 25) {
                feature("paintbrush.pointed", "Multiple highlights")
                feature("calendar", "Precise time filters")
                feature("text.alignleft", "Stack traces, untangled")
            }.padding(.bottom, 35)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 70)
    }
    private func feature(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 10)).foregroundStyle(Palette.muted)
    }
}

struct StatusBar: View {
    @ObservedObject var workspace: Workspace
    var body: some View {
        HStack(spacing: 8) {
            if workspace.busy {
                ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 12, height: 12)
                Text("Reading log…")
            } else {
                Circle().fill(Palette.accent.opacity(0.7)).frame(width: 4, height: 4)
                Text(workspace.active == nil ? "Ready when you are" : "\(Format.count(Int(workspace.summary?.lines ?? 0))) lines indexed")
            }
            Spacer()
            if !workspace.selectedPositions.isEmpty {
                Text("\(Format.count(workspace.selectedPositions.count)) \(workspace.selectedPositions.count == 1 ? "row" : "rows") selected")
            }
            if let summary = workspace.summary {
                if summary.gzip {
                    Text("Gzip").help("\(Format.bytes(summary.source_bytes)) compressed · \(Format.bytes(summary.bytes)) of log text. The archive is kept unchanged.")
                    Text("·")
                }
                Text(summary.encoding).help("Detected text encoding. UTF-8 is preferred; files containing invalid UTF-8 bytes are read as ISO-8859-1 (Latin-1).")
                Text("·")
                Text("Index \(summary.index_ms) ms · Search \(summary.query_ms) ms").monospacedDigit()
            }
            Text("·").padding(.horizontal, 4)
            Text("Rust engine").foregroundStyle(Palette.muted.opacity(0.7))
            Text("·").padding(.horizontal, 4)
            Text("\(TimeZone.current.abbreviation() ?? "Local")")
        }.font(.system(size: 10)).foregroundStyle(Palette.muted).padding(.horizontal, 19).frame(height: 28)
            .background(.bar).overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
    }
}
