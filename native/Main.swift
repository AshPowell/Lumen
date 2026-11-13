import AppKit
import SwiftUI

enum LaunchOptions {
    static func value(after flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag), index + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[index + 1]
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let workspace = Workspace()
    private var mainWindow: NSWindow?
    private var menuActions: [String: () -> Void] = [:]
    private var recentMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = workspace.appearance == .system ? nil : NSAppearance(named: workspace.appearance == .dark ? .darkAqua : .aqua)
        createMenus()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 940),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Lumen"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .windowBackgroundColor
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = NSSize(width: 1100, height: 750)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView(workspace: workspace))
        window.center()
        mainWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let mode = LaunchOptions.value(after: "--appearance"), let appearance = AppAppearance(rawValue: mode) { workspace.appearance = appearance }
        if let path = LaunchOptions.value(after: "--folder") { workspace.openFolder(URL(fileURLWithPath: path)) }
        if let path = LaunchOptions.value(after: "--file") { workspace.open(URL(fileURLWithPath: path)) }
        else if CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--snapshot") { workspace.openDemo() }
        else if LaunchOptions.value(after: "--folder") == nil,
                let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            workspace.open(URL(fileURLWithPath: path))
        }
        if let path = LaunchOptions.value(after: "--snapshot") { capturePreview(path: path, attempts: 0) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { workspace.open($0) }
        mainWindow?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow?.makeKeyAndOrderFront(nil)
        return false
    }

    private func createMenus() {
        let bar = NSMenu()
        NSApp.mainMenu = bar
        let appMenu = submenu("Lumen", in: bar)
        add("About Lumen", to: appMenu) { NSApp.orderFrontStandardAboutPanel(nil) }
        NSApp.servicesMenu = submenu("Services", in: appMenu)
        appMenu.addItem(.separator())
        add("Hide Lumen", key: "h", to: appMenu) { NSApp.hide(nil) }
        add("Hide Others", key: "h", modifiers: [.command, .option], to: appMenu) { NSApp.hideOtherApplications(nil) }
        add("Show All", to: appMenu) { NSApp.unhideAllApplications(nil) }
        appMenu.addItem(.separator())
        add("Quit Lumen", key: "q", to: appMenu) { NSApp.terminate(nil) }
        let file = submenu("File", in: bar)
        add("Open Log…", key: "o", to: file, action: workspace.chooseFile)
        add("Open Folder…", key: "o", modifiers: [.command, .shift], to: file, action: workspace.chooseFolder)
        recentMenu = submenu("Open Recent", in: file)
        add("Explore Sample", to: file, action: workspace.openDemo)
        file.addItem(.separator())
        add("Close Log", key: "w", to: file) { [weak self] in
            guard let self else { return }
            if let window = NSApp.keyWindow, window.windowController is EntryInspectorWindowController {
                window.performClose(nil)
                return
            }
            if let id = self.workspace.activeID { self.workspace.close(id) }
            else { self.mainWindow?.performClose(nil) }
        }
        add("Export Filtered Log…", key: "e", modifiers: [.command, .shift], to: file, action: workspace.exportVisible)
        add("Export Selected Entries…", to: file, action: workspace.exportSelected)
        let edit = submenu("Edit", in: bar)
        let editActions: [(String, String, String, NSEvent.ModifierFlags)] = [
            ("Undo", "undo:", "z", .command), ("Redo", "redo:", "z", [.command, .shift]),
            ("Cut", "cut:", "x", .command), ("Copy", "copy:", "c", .command),
            ("Paste", "paste:", "v", .command), ("Select All", "selectAll:", "a", .command)
        ]
        for (title, selector, key, modifiers) in editActions {
            let item = NSMenuItem(title: title, action: NSSelectorFromString(selector), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            edit.addItem(item)
        }
        let find = submenu("Find", in: bar)
        add("Find in Log or Entry", key: "f", to: find) { [workspace] in
            if let inspector = NSApp.keyWindow?.windowController as? EntryInspectorWindowController { inspector.find() }
            else { workspace.searchFocused = true }
        }
        add("Next Match", key: "g", to: find) { [workspace] in
            if let inspector = NSApp.keyWindow?.windowController as? EntryInspectorWindowController { inspector.findNext() }
            else if let window = NSApp.keyWindow, DetailText.findBarVisible(in: window) { _ = DetailText.performFind(.nextMatch, in: window) }
            else { workspace.jumpMatch() }
        }
        add("Previous Match", key: "g", modifiers: [.command, .shift], to: find) { [workspace] in
            if let inspector = NSApp.keyWindow?.windowController as? EntryInspectorWindowController { inspector.findNext(backwards: true) }
            else if let window = NSApp.keyWindow, DetailText.findBarVisible(in: window) { _ = DetailText.performFind(.previousMatch, in: window) }
            else { workspace.jumpMatch(backwards: true) }
        }
        find.addItem(.separator())
        add("Add Highlight", key: "h", modifiers: [.command, .shift], to: find) { [workspace] in workspace.addRule() }
        add("Copy Selected Entries", key: "c", modifiers: [.command, .shift], to: find) { [workspace] in
            if let inspector = NSApp.keyWindow?.windowController as? EntryInspectorWindowController { inspector.copyEntry() }
            else { workspace.copySelected() }
        }
        add("Toggle Bookmark", key: "b", to: find) { [workspace] in
            if let inspector = NSApp.keyWindow?.windowController as? EntryInspectorWindowController { inspector.toggleBookmark() }
            else if let row = workspace.selectedRow { workspace.toggleBookmark(row.id) }
        }
        let view = submenu("View", in: bar)
        add("Reload Log", key: "r", to: view, action: workspace.refresh)
        add("Pause Live Updates", key: "l", modifiers: [.command, .shift], to: view, action: workspace.toggleLiveUpdates)
        add("Auto-scroll to Latest", key: "a", modifiers: [.command, .shift], to: view) { [workspace] in workspace.autoScroll.toggle() }
        add("Jump to Live", key: "j", modifiers: [.command, .shift], to: view, action: workspace.jumpToLive)
        add("Show Inspector", key: "i", modifiers: [.command, .option], to: view) { [workspace] in workspace.inspectorVisible.toggle() }
        add("Show Timeline", key: "t", modifiers: [.command, .shift], to: view) { [workspace] in workspace.timelineVisible.toggle() }
        add("Show Minimap", key: "m", modifiers: [.command, .shift], to: view) { [workspace] in workspace.minimapVisible.toggle() }
        add("Open Entry in Window", key: "\r", modifiers: [.command, .option], to: view) { [workspace] in
            if let position = workspace.selectedPosition { workspace.openEntryWindow(position) }
        }
        add("Collapse All Entries", to: view) { [workspace] in workspace.expanded.removeAll() }
        add("Merge Entries in Same Second", to: view) { [workspace] in workspace.setMergeSameTime(!workspace.mergeSameTime) }
        add("Group All Duplicates", to: view) { [workspace] in workspace.setAllGroups(expanded: false) }
        add("Expand All Duplicates", to: view) { [workspace] in workspace.setAllGroups(expanded: true) }
        add("Wrap Entry Messages", to: view) { [workspace] in workspace.wrapMessages.toggle() }
        view.addItem(.separator())
        add("Larger Text", key: "+", to: view) { [workspace] in workspace.fontSize = min(19, workspace.fontSize + 1) }
        add("Smaller Text", key: "-", to: view) { [workspace] in workspace.fontSize = max(11, workspace.fontSize - 1) }
        add("Enter Full Screen", key: "f", modifiers: [.command, .control], to: view) { NSApp.keyWindow?.toggleFullScreen(nil) }
        let appearance = submenu("Appearance", in: view)
        for mode in AppAppearance.allCases { add(mode.name, to: appearance) { [workspace] in workspace.appearance = mode } }
        let windows = submenu("Window", in: bar)
        add("Minimise", key: "m", to: windows) { NSApp.keyWindow?.miniaturize(nil) }
        add("Zoom", to: windows) { NSApp.keyWindow?.zoom(nil) }
        NSApp.windowsMenu = windows
    }

    private func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.delegate = self
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        parent.addItem(item)
        return menu
    }
    private func add(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [.command], to menu: NSMenu, action: @escaping () -> Void) {
        let identifier = UUID().uuidString
        menuActions[identifier] = action
        let item = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.representedObject = identifier
        menu.addItem(item)
    }
    @objc private func invoke(_ sender: NSMenuItem) {
        if let identifier = sender.representedObject as? String { menuActions[identifier]?() }
    }
    @objc private func openRecent(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { workspace.open(URL(fileURLWithPath: path)) }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentMenu {
            menu.removeAllItems()
            for path in workspace.recentPaths {
                let item = NSMenuItem(title: URL(fileURLWithPath: path).lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = path; item.toolTip = path
                menu.addItem(item)
            }
        }
        for item in menu.items {
            switch item.title {
            case "Close Log", "Close Window": item.title = NSApp.keyWindow?.windowController is EntryInspectorWindowController ? "Close Window" : "Close Log"
            case "Pause Live Updates", "Resume Live Updates": item.title = workspace.follow ? "Pause Live Updates" : "Resume Live Updates"
            case "Auto-scroll to Latest": item.state = workspace.autoScroll ? .on : .off
            case "Show Inspector": item.state = workspace.inspectorVisible ? .on : .off
            case "Show Timeline": item.state = workspace.timelineVisible ? .on : .off
            case "Merge Entries in Same Second": item.state = workspace.mergeSameTime ? .on : .off
            case "Show Minimap": item.state = workspace.minimapVisible ? .on : .off
            case "Wrap Entry Messages": item.state = workspace.wrapMessages ? .on : .off
            case "System", "Light", "Dark": item.state = item.title == workspace.appearance.name ? .on : .off
            default: break
            }
        }
    }

    private func capturePreview(path: String, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            guard !self.workspace.busy, !self.workspace.folderBusy, let results = self.workspace.results,
                  let view = self.mainWindow?.contentView else {
                if attempts < 100 { self.capturePreview(path: path, attempts: attempts + 1) }
                else { fputs("Preview timed out: \(self.workspace.error ?? "loading log").\n", stderr); exit(1) }
                return
            }
            if let position = (0..<results.summary.visible).first(where: { results.row($0)?.level == "ERROR" }) {
                self.workspace.select(position); self.workspace.scrollTarget = position
            }
            if CommandLine.arguments.contains("--both-themes") { self.workspace.appearance = .dark }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.writePreview(view: view, path: path)
                print("Verified native view: \(results.summary.total) entries, \(self.workspace.folders.reduce(0) { $0 + $1.fileCount }) folder files, \(self.workspace.selectedRow?.exceptions.count ?? 0) selected exception sections")
                if CommandLine.arguments.contains("--both-themes") {
                    self.workspace.appearance = .light
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        self.writePreview(view: view, path: URL(fileURLWithPath: path).deletingPathExtension().path + "-light.png")
                        exit(0)
                    }
                } else { exit(0) }
            }
        }
    }
    private func writePreview(view: NSView, path: String) {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
        do { try data.write(to: URL(fileURLWithPath: path)); print("Preview saved: \(path)") }
        catch { fputs("\(error)\n", stderr); exit(1) }
    }
}

@main
enum LumenApplication {
    static func main() {
        if let path = LaunchOptions.value(after: "--check-folder") {
            do {
                let files = try LogFolder.read(URL(fileURLWithPath: path))
                print("\(files.reduce(0) { $0 + $1.fileCount }) supported log files; \(files.count) root items")
                exit(0)
            } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
        }
        if let path = LaunchOptions.value(after: "--check") {
            do {
                let index = try LogIndex(path: path)
                let results = try LogResults(index: index, config: [:])
                print(String(decoding: consumeString(lumen_summary(results.handle)), as: UTF8.self))
                if results.summary.visible > 0 { print(String(decoding: consumeString(lumen_row(results.handle, 0, true)), as: UTF8.self)) }
                exit(0)
            } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
        }
        // Apply the native fading scrollbar preference only to this app, including
        // SwiftUI scroll views, without changing the system-wide setting.
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}
