# Lumen

A native macOS log viewer with a SwiftUI/AppKit interface and a Rust indexing and search engine. Inspired by the workflow of [klogg](https://github.com/variar/klogg); implemented independently, without copying klogg source code.

## Run

Open `build/Lumen.app` in Finder. Choose **Open log file**, **Open folder**, drop files or folders into the window, or choose **Explore a sample**. The sidebar lets you browse folders and switch between open files.

The current build targets Apple Silicon and macOS 26 or later, matching the installed Rust standard library's deployment target. It is signed locally for development, rather than notarised for distribution. Supporting older macOS releases requires a Rust toolchain built for the older deployment target and verification on that release.

## Build

Built with the installed macOS SDK, Swift 6.4 and Rust 1.99.1. The build uses Swift 5 language mode and Rust's 2024 edition.

```sh
cd /Users/ash/Projects/Lumen
zsh scripts/build.sh
```

The build uses Cargo's offline cache and the saved `engine/Cargo.lock`. On another machine, fetch the Rust dependencies once with `cargo fetch --manifest-path engine/Cargo.toml --locked` before building. No Node.js or web frontend is used. `swiftc` links the Rust static library directly into the macOS executable.

## Working with logs

- **Folders:** use **File → Open Folder…** (⇧⌘O), the sidebar folder button or drag-and-drop. Browse supported logs in subfolders, filter their filenames, then click a file to open it. Only selected files are indexed. Files sort naturally with newer dated filenames first. Right-click a folder for Refresh, Show in Finder or Remove. Compressed logs and hidden files are omitted, and directory symlinks are not followed.
- **Appearance and reading:** choose **System**, **Light** or **Dark** at the bottom of the sidebar or from the View menu. The preference is saved. Toolbar text-size buttons change the log and detail text size, and the wrapping button switches between compact and wrapped headlines.
- **Highlights:** click **Add term** in the sidebar for each word or phrase you want coloured, for example `timeout` and `SQLSTATE`. Each row has its own colour, optional **Regex** and **Case** settings, and an enable/disable button. Highlights appear in headlines, expanded entries and the Overview, Stack trace, Context and Raw detail views. Counts show matching entries within the current filters. **Only show highlighted entries** optionally filters by any or all enabled terms; leave it off to retain surrounding entries.
- **Matches in collapsed entries:** a coloured matched-term badge appears on every entry containing a highlight, including matches in hidden context, stack traces or a clipped headline. Click it to see **Highlight matches** at the top of Overview: excerpts centred on the first match for each enabled term, with original line numbers and highlight colours. These excerpts can reach beyond both the 16 KiB row preview and the 2 MB raw-view limit. Opening them holds your reading position while Live continues; use **Jump to live** to return to following.
- **Search:** **Search to filter entries…** narrows the log independently of Highlights. Changing or clearing it keeps your highlight terms and colours. Search and highlight expressions use Rust `regex` syntax when **Regex** is on; lookaround and backreferences are not supported. For example, `timeout|refused` highlights either word in one colour. Searches operate on individual physical lines and include stack traces.
- **Dates:** choose a start and end time, or click a timeline column to focus on that interval. Explicit timezone offsets are respected. Dates without an offset use the Mac's local timezone; traditional syslog dates use the current year. Entries without a recognised timestamp are excluded when a date filter is active.
- **Levels:** combine severity chips to show selected levels. **All levels** clears that filter. Unclassified entries remain visible under All levels.
- **Multiline entries:** in Laravel/Monolog logs, each dated `[date] channel.LEVEL:` header starts an entry and all following lines belong to it until the next Laravel header. This includes unindented exception endings, context and previous exceptions. Other formats use generic headline/continuation detection. Use the disclosure arrow or select a row and press Space/Left/Right. Inline expansion previews application stack frames when available, or up to eight continuation lines. Expand/collapse state resets after a filter or file refresh.
- **Entry details:** double-click an entry to inspect it in a separate, resizable window, including when the Details pane is hidden. You can also use **Open in window** in the Details pane or ⌥⌘Return. Each window stays on its entry while you select other rows, switch files, follow live updates or close the source log. Reopening the same entry focuses its existing window and refreshes any appended content. Copy and bookmarks target the inspected entry; bookmarks become unavailable if its source log closes or is replaced. Text size, appearance and highlight terms update across inspectors. ⌘W closes the inspector window without closing its log. Both the pop-out and the resizable pane below the log have **Overview**, **Message**, **Stack trace**, **Context** and **Raw** tabs. Laravel exception strings are decoded for reading, including context that starts below a multiline message. PHP fatal errors and `Next` exception chains have separate stack frames for each cause. The first useful trace is selected initially; command-line-only entry points keep framework frames visible. The headline excludes the appended context object. Application frames are shown first, and the stack view can show all framework frames or select previous exceptions in a chain. Context appears as formatted JSON. Raw shows the original text. Message automatically detects and formats JSON objects, arrays and XML blocks alongside ordinary text, including multiple formats in one entry. Overview previews the detected blocks and links to the complete formatted message. For JSON log files, Message lets you switch between the decoded message field and the whole record, including metadata. Copy preserves the original entry text. The detail limit is 2 MB per entry.
- **Message formatting:** syntax colours apply to JSON keys, strings, numbers and booleans, and XML tags, attributes, entities and comments. Your highlight colours take priority. Formatting preserves surrounding prose and original JSON tokens, including field order, duplicate keys and exact numbers. XML mixed content and xml:space preserve their original spacing. Raw, Copy Entry and export retain the original log text. Detection is cached for selected entries and bounded to 64 blocks, 128 candidates, 256 Ki UTF-16 code units per block and 4 Mi code units of formatted output; larger or unrecognised content stays available in its original form.
- **Bookmarks:** mark rows and use the bookmark filter. Bookmarks are held in memory for the open file and cleared when truncation, replacement, or a same-size rewrite rebuilds it. Highlight rules and recent file paths are saved locally.
- **Live updates:** on by default for the active file. Native file and folder notifications trigger updates in batches of around 100 ms, with a once-per-second fallback check. New entries immediately use your current search, date/level filters and highlight terms, including text appended to an existing multiline entry. **Pause** (⇧⌘L) freezes automatic updates and scrolling; **Resume** catches up with entries written meanwhile. Manual Reload remains available while paused (⌘R).
- **Auto-scroll:** on by default. Clicking an entry or scrolling up with the mouse, trackpad or scrollbar automatically suspends auto-scroll while live updates and highlighting continue. Up Arrow, Page Up and Home also suspend it. Your reading position stays put until you choose **Jump to live** (⇧⌘J), which returns to the newest entry under your current filters and resumes auto-scroll; it also resumes Live if paused. You can still toggle auto-scroll with ⇧⌘A or the button below the log. Live append updates retain expanded rows and the selected entry.
- **Rotation and truncation:** appending reindexes from the last entry; truncation or replacement rebuilds the index and clears obsolete bookmarks and expansion state. While a rotated file is missing, Live shows **Waiting for file** and reconnects when a new file appears at the same path. It watches the selected filename; open the new dated file to follow a Laravel daily log after midnight.
- **Export:** exports visible entries in their original order as UTF-8 text. Newlines are normalised. Entries larger than the inspector limit cancel export with an explanation, preventing an incomplete export.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O | Open files |
| ⇧⌘O | Open a folder |
| ⌘W | Close the inspector window or active log |
| ⌥⌘Return | Open the selected entry in a separate window |
| ⌘F | Focus search |
| ⌘G / ⇧⌘G | Next / previous match |
| ⇧⌘H | Add a highlight |
| ⌘B | Toggle selected bookmark |
| ⇧⌘C | Copy raw selected entry |
| ⌘R | Reload file |
| ⇧⌘L | Pause / resume live updates |
| ⇧⌘A | Toggle auto-scroll to the latest entry |
| ⇧⌘J | Jump to live and resume auto-scroll |
| ⌥⌘I | Toggle inspector |
| ⇧⌘E | Export filtered log |

## Parsing and performance

Recognises ISO 8601, bracketed Laravel/Monolog dates, common/combined access-log dates, traditional syslog, and JSON Lines with `timestamp`, `datetime`, `time`, `@timestamp` or `date` fields. JSON severity comes from `level`, `severity` or `level_name`; message text comes from `message` or `msg`.

After a Laravel header is detected, the file uses Laravel entry boundaries. A different format appended inside that file is treated as part of the current Laravel entry. Separate JSON Lines files still use JSON Lines parsing. Laravel levels such as `CRITICAL` keep their original labels; the **Critical+** filter includes fatal, critical, alert and emergency entries.

The engine streams the source into an in-memory offset/metadata index. The native `NSTableView` creates visible cells as required; row text is read from disk and cached. It does not retain the entire log as strings. Memory still grows with the number of entries, filter results, and largest individual line searched. Each entry's first 16 KiB is used for headline detection and row previews. Searches scan the complete entry, including content beyond that preview limit.

This first version supports UTF-8 and ASCII. Invalid UTF-8 bytes display as replacement characters. UTF-16 and detected binary files are rejected with an explanation. Compressed logs, arbitrary custom parsing profiles, persistent bookmarks, cancellation of an already running search, and klogg's complete encoding/regex feature set are not implemented.

For a command-line check of the compiled Swift–Rust bridge:

```sh
build/Lumen.app/Contents/MacOS/Lumen --check examples/sample.log
```

To open the bundled demonstration on launch:

```sh
build/Lumen.app/Contents/MacOS/Lumen --demo
```

To browse a folder and open a particular log on launch:

```sh
build/Lumen.app/Contents/MacOS/Lumen \
  --folder /Users/ash/Projects/pmr-wms/storage/logs \
  --file /Users/ash/Projects/pmr-wms/storage/logs/laravel-2026-09-29.log
```
