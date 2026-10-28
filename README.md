# Lumen

A native macOS log viewer with a SwiftUI/AppKit interface and a Rust indexing and search engine.

## Run

Open `build/Lumen.app` in Finder. Choose **Open log file**, **Open folder**, drop files or folders into the window, or choose **Explore a sample**. The sidebar lets you browse folders and switch between open files.

The current build targets Apple Silicon and macOS 26 or later, matching the installed Rust standard library's deployment target. It is signed locally for development, rather than notarised for distribution. Supporting older macOS releases requires a Rust toolchain built for the older deployment target and verification on that release.

## Build

Built with the installed macOS SDK, Swift 6.4 and Rust 1.99.1. The build uses Swift 5 language mode and Rust's 2024 edition.

From the repository root:

```sh
zsh scripts/build.sh
```

The build uses Cargo's offline cache and the saved `engine/Cargo.lock`. On another machine, fetch the Rust dependencies once with `cargo fetch --manifest-path engine/Cargo.toml --locked` before building. No Node.js or web frontend is used. `swiftc` links the Rust static library directly into the macOS executable. Compiler files are built in a temporary directory and removed on exit. Source and dependency paths are remapped to neutral build paths, and the build rejects an executable containing the current user's home or project path.

## Working with logs

- **Folders:** use **File → Open Folder…** (⇧⌘O), the sidebar folder button or drag-and-drop. Browse supported logs in subfolders, filter their filenames, then click a file to open it. Only selected files are indexed. Files sort naturally with newer dated filenames first. Right-click a folder for Refresh, Show in Finder or Remove. Gzip-compressed logs such as `.log.gz` and `.log.1.gz` are included. Other compressed formats and hidden files are omitted, and directory symlinks are not followed.
- **Appearance and reading:** choose **System**, **Light** or **Dark** at the bottom of the sidebar or from the View menu. The preference is saved. The sidebar and toolbar use Apple's Liquid Glass design, following system transparency and accessibility settings. Action buttons use the standard rounded macOS bordered and prominent styles. The sidebar has a fixed width and its glass extends into the title bar. Native overlay scrollbars stay thin and fade away when idle throughout the app. Highlights use soft fills with separate, contrasting text colours. Logs and details keep solid reading backgrounds, with subtle cards and clearer stack-frame text in both themes. Toolbar text-size buttons change the log and detail text size, and the wrapping button switches between compact and wrapped headlines.
- **Highlights:** click **Add term** in the sidebar for each word or phrase you want coloured, for example `timeout` and `SQLSTATE`. Each row has its own colour, optional **Regex** and **Case** settings, and an enable/disable button. Highlights appear in headlines, expanded entries and the Overview, Stack trace, Context and Raw detail views. Counts show matching entries within the current filters. **Only show highlighted entries** optionally filters by any or all enabled terms; leave it off to retain surrounding entries.
- **Matches in collapsed entries:** a coloured matched-term badge appears on every entry containing a highlight, including matches in hidden context, stack traces or a clipped headline. Click it to see **Highlight matches** at the top of Overview: excerpts centred on the first match for each enabled term, with original line numbers and highlight colours. These excerpts can reach beyond both the 16 KiB row preview and the 16 MiB raw-view limit. Opening them holds your reading position while Live continues; use **Jump to live** to return to following. Each Overview excerpt has **Jump to highlight**, which opens the complete formatted **Message** view at that term. **Message**, **Context** and **Raw** offer **Previous highlight** and **Next highlight** with a match counter. Navigation follows the coloured matches in the current view, wraps at either end and switches Raw parts automatically.
- **Search:** **Search to filter entries…** narrows the log independently of Highlights. Changing or clearing it keeps your highlight terms and colours. Search and highlight expressions use Rust `regex` syntax when **Regex** is on; lookaround and backreferences are not supported. For example, `timeout|refused` highlights either word in one colour. Searches operate on individual physical lines and include stack traces.
- **Dates:** hover over a timeline bar to gently enlarge it and immediately see its date/time range, entry count and error count beneath the chart. Native tooltips show the same information, including milliseconds and the local timezone. Click a bar to focus on that interval; an outline marks the selected time window while the full timeline stays visible, so another peak remains directly clickable. The chart follows your search, highlight, level and bookmark filters without narrowing to the date filter. Choose All time in the date filter to clear the selection, or choose a custom start and end time. Hovering keeps the chart and surrounding controls in place and respects Reduce Motion. Explicit timezone offsets are respected. Dates without an offset use the Mac's local timezone; traditional syslog dates use the current year. Entries without a recognised timestamp are excluded when a date filter is active.
- **Timeline visibility:** use **Timeline** beside the level filters, **View → Show Timeline**, or ⇧⌘T to hide or show the chart. Lumen remembers your choice across launches. Hiding the chart leaves the date filter active and gives the log list more space.
- **Minimap:** the right edge of the log list shows miniature message text for the entries in your current view, a shaded viewport and a line for the selected entry. Short logs keep compact lines at the top; large logs use a sampled overview that fits the available height. Gold markers show main-search matches; sidebar highlight colours mark every matching entry, including matches hidden inside collapsed bodies. Filtering, wrapping and expanding entries keep the preview, markers and viewport aligned with the table. Click the preview to jump, click the coloured ruler to reveal the nearest matching entry, or grab and drag the shaded viewport to scroll without a jump on mouse-down. Browsing holds your reading position while Live continues. Use **Minimap** beside the level filters, **View → Show Minimap**, or ⇧⌘M to hide or show it; the preference is saved. Marker aggregation is bounded to 2,048 buckets. Actual text previews read at most 1 KiB for each of up to 1,024 samples in the background, and scrolling reuses the cached image. Arrow/Page Up/Page Down/Home/End keys and accessibility increment/decrement actions also work when the minimap has focus.
- **Source links:** click an underlined file reference to open VS Code at its line and optional column. Links work in log headlines, expanded previews and all entry-detail tabs, including separate inspector windows. Recognises `file.php:42`, `file.php:42:5`, `file.php(42)` and `file.php on line 42`; quoted paths can include spaces. Relative paths are resolved from the log folder and its parents. For a server path that is unavailable locally, choose the corresponding local source file when prompted; Lumen remembers matching folder prefixes for later links. VS Code must be installed. Links use its [documented file URL format](https://code.visualstudio.com/docs/configure/command-line#_opening-vs-code-with-urls).
- **Levels:** combine severity chips to show selected levels. **All levels** clears that filter. Unclassified entries remain visible under All levels.
- **Selection:** click for a single entry, Shift-click to select a range, or Command-click/Control-click to toggle individual entries. Keyboard selection and ⌘A also work. Right-click a selected row to copy or export the complete selection; right-clicking an unselected row selects it first. ⌘C and ⇧⌘C copy selected entries, and **File → Export Selected Entries…** saves them as a separate `.log` file. Entries stay in file order with their complete multiline bodies and original timestamps. The status bar shows the selection count. Live appends retain the selection; filtering, switching files and replacing or truncating a log clear it.
- **Web server logs:** open Apache/Nginx common or combined access logs, their standard error logs, and IIS W3C logs. Access responses use **Info** for HTTP 1xx–3xx, **Warning** for 4xx and **Error** for 5xx, so level filters and the timeline also work for requests. Error-log severity comes from the logged level. IIS reads the column order from `#Fields:` and treats its dates as UTC. Apache/Nginx logs respect explicit offsets; error dates without offsets use the Mac’s timezone. Folder browsing includes `access_log`, `error_log` and numbered rotations, including gzip files. Custom server formats remain readable as text but may need added parsing rules. Format references: [Apache](https://httpd.apache.org/docs/2.4/logs.html), [Nginx](https://nginx.org/en/docs/http/ngx_http_log_module.html), [IIS W3C](https://learn.microsoft.com/en-us/iis/configuration/system.applicationHost/log/centralW3CLogFile).
- **OpenVPN logs:** recognises dates such as `[Sep 7, 2026, 11:00:04]`, including events joined by `⏎` symbols on a single physical line. Continuation text and configuration blocks stay with their dated event. Dates without an offset use the Mac’s timezone. Raw, copy and export preserve the original return symbols and content.
- **Multiline entries:** in Laravel/Monolog logs, each dated `[date] channel.LEVEL:` header starts an entry and all following lines belong to it until the next Laravel header. This includes unindented exception endings, context and previous exceptions. Other formats use generic headline/continuation detection. Use the disclosure arrow or select a row and press Space/Left/Right. Inline expansion previews application stack frames when available, or up to eight continuation lines. Expand/collapse state resets after a filter or file refresh.
- **Entry details:** double-click an entry to inspect it in a separate, resizable window, including when the Details pane is hidden. You can also use **Open in window** in the Details pane or ⌥⌘Return. Each window stays on its entry while you select other rows, switch files, follow live updates or close the source log. Reopening the same entry focuses its existing window and refreshes any appended content. Copy and bookmarks target the inspected entry; bookmarks become unavailable if its source log closes or is replaced. Text size, appearance and highlight terms update across inspectors. ⌘W closes the inspector window without closing its log. Both the pop-out and the resizable pane below the log have **Overview**, **Message**, **Stack trace**, **Context** and **Raw** tabs. Laravel exception strings are decoded for reading, including context that starts below a multiline message. PHP fatal errors and `Next` exception chains have separate stack frames for each cause. The first useful trace is selected initially; command-line-only entry points keep framework frames visible. The headline excludes the appended context object. Application frames are shown first, and the stack view can show all framework frames or select previous exceptions in a chain. Context appears as formatted JSON. Raw shows the original text. Message automatically detects and formats JSON objects, arrays and XML blocks alongside ordinary text, including multiple formats in one entry. Overview previews the detected blocks and links to the complete formatted message. For JSON log files, Message lets you switch between the decoded message field and the whole record, including metadata. Copy preserves the original entry text. The detail limit is 16 MiB per entry. Large entries without a stack trace or highlight excerpts open directly in Message; Overview keeps a short preview linked to the complete message.
- **Message formatting:** syntax colours apply to JSON keys, strings, numbers and booleans, and XML tags, attributes, entities and comments. Your highlight colours take priority. Formatting preserves surrounding prose and original JSON tokens, including field order, duplicate keys and exact numbers. XML mixed content and xml:space preserve their original spacing. Raw, Copy Entry and export retain the original log text. Very long unformatted lines are divided into navigable parts to keep scrolling responsive; Copy Entry still copies the complete original entry. Detection is cached for selected entries and bounded to 64 blocks, 128 candidates, 16 Mi UTF-16 code units per block and 64 Mi code units of formatted output; larger or unrecognised content stays available in its original form. Formatting and syntax scanning run in the background. The native TextKit 2 reader lays out and colours paragraphs as they come into view, including syntax tokens that span lines, so large formatted payloads do not require laying out every line before reading.
- **Separate trace fields:** Laravel context containing a PHP backtrace in `trace`, with optional `file` and `line` fields, appears as a structured stack trace with source links. Parsed trace text moves out of the Context view, leaving the other fields available there. The Message view defaults to the complete message before the context; choose **Whole entry** for the original record. Standalone `<br>`, `<br/>` and `<br />` tags in prose appear as line breaks in the inspector and formatted message. JSON string values and complete XML documents keep their tags intact. Raw, Copy Entry and export preserve the source text.
- **Bookmarks:** mark rows and use the bookmark filter. Bookmarks are held in memory for the open file and cleared when truncation, replacement, or a same-size rewrite rebuilds it. Highlight rules and recent file paths are saved locally.
- **Live updates:** on by default for the active file. Native file and folder notifications trigger updates in batches of around 100 ms, with a once-per-second fallback check. New entries immediately use your current search, date/level filters and highlight terms, including text appended to an existing multiline entry. **Pause** (⇧⌘L) freezes automatic updates and scrolling; **Resume** catches up with entries written meanwhile. Manual Reload remains available while paused (⌘R).
- **Auto-scroll:** on by default. Clicking an entry or scrolling up with the mouse, trackpad or scrollbar automatically suspends auto-scroll while live updates and highlighting continue. Up Arrow, Page Up and Home also suspend it. Your reading position stays put until you choose **Jump to live** (⇧⌘J), which returns to the newest entry under your current filters and resumes auto-scroll; it also resumes Live if paused. You can still toggle auto-scroll with ⇧⌘A or the button below the log. Live append updates retain expanded rows and the selected entry.
- **Rotation and truncation:** appending reindexes from the last entry; truncation or replacement rebuilds the index and clears obsolete bookmarks and expansion state. While a rotated file is missing, Live shows **Waiting for file** and reconnects when a new file appears at the same path. It watches the selected filename; open the new dated file to follow a Laravel daily log after midnight.
- **Gzip logs:** open `.gz` logs directly from the file chooser, drag-and-drop, recent files or the folder browser. The archive is streamed into private temporary disk storage before indexing; the source archive stays unchanged and the full decoded log is not retained in memory. Search, highlights, the minimap, details, copy and UTF-8 export work with the decoded text. The status bar shows **Gzip**; hover to compare compressed and decoded sizes. Gzip files containing multiple concatenated members are read completely. Damaged or incomplete archives report a decompression error. Unchanged archives reuse the decoded data on reload; changed archives are decompressed and reindexed, clearing obsolete bookmarks. Live watches the original archive. Temporary disk space is reclaimed automatically when its final reader closes.
- **Export:** exports visible entries, or just selected entries, in their original order as UTF-8 text. Newlines are normalised. IIS W3C exports include the relevant `#Fields:` declarations so the selected requests reopen with their original dates and status levels. Entries larger than the inspector limit cancel copy/export with an explanation, preventing incomplete output.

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
| ⌘C / ⇧⌘C | Copy raw selected entries |
| ⌘R | Reload file |
| ⇧⌘L | Pause / resume live updates |
| ⇧⌘A | Toggle auto-scroll to the latest entry |
| ⇧⌘J | Jump to live and resume auto-scroll |
| ⌥⌘I | Toggle inspector |
| ⇧⌘T | Hide / show timeline |
| ⇧⌘M | Hide / show minimap |
| ⇧⌘E | Export filtered log |

## Parsing and performance

Recognises ISO 8601, bracketed Laravel/Monolog dates, Apache/Nginx access and error dates, IIS W3C fields, OpenVPN month-name dates, traditional syslog, and JSON Lines with `timestamp`, `datetime`, `time`, `@timestamp` or `date` fields. JSON severity comes from `level`, `severity` or `level_name`; message text comes from `message` or `msg`.

After a Laravel header is detected, the file uses Laravel entry boundaries. A different format appended inside that file is treated as part of the current Laravel entry. Separate JSON Lines files still use JSON Lines parsing. Laravel levels such as `CRITICAL` keep their original labels; the **Critical+** filter includes fatal, critical, alert and emergency entries.

The engine streams the source into an in-memory offset/metadata index. The native `NSTableView` creates visible cells as required; row text is read from disk and cached. It does not retain the entire log as strings. Memory still grows with the number of entries, filter results, and largest individual line searched. Each entry's first 16 KiB is used for headline detection and row previews. Searches scan the complete entry, including content beyond that preview limit.

Supports UTF-8, ASCII and ISO-8859-1 (Latin-1). Indexing validates the complete file as UTF-8, including bytes beyond row previews, and falls back to Latin-1 when validation fails. The status bar shows the detected encoding. Files whose bytes are valid in both encodings are read as UTF-8. Latin-1 decoding also applies to search, highlights, details, copy and UTF-8 export. ISO-8859-1 is distinct from Windows-1252. During live appends, a trailing incomplete UTF-8 character remains UTF-8 until the following bytes arrive. UTF-16 and detected binary files are rejected with an explanation. Gzip logs use the same text-encoding rules. Other compressed formats, arbitrary custom parsing profiles, persistent bookmarks, and cancellation of an already running search are not implemented.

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
  --folder /path/to/logs \
  --file /path/to/logs/application.log
```
