# Lumen user guide

[Back to the README](../README.md)

- [Open and follow logs](#open-and-follow-logs)
- [Search and navigate](#search-and-navigate)
- [Read entries](#read-entries)
- [Save and share](#save-and-share)
- [Privacy](#privacy)
- [Log formats](#log-formats)
- [Shortcuts](#shortcuts)
- [Parsing and performance](#parsing-and-performance)
- [Launch from Terminal](#launch-from-terminal)

## Open and follow logs

### Folders

Use **File → Open Folder…** (⇧⌘O), the sidebar folder button or drag-and-drop. Browse supported logs in subfolders, filter their filenames, then click a file to open it. Only selected files are indexed. Files sort naturally with newer dated filenames first. Right-click a folder for Refresh, Show in Finder or Remove.

Gzip-compressed logs such as `.log.gz` and `.log.1.gz` are included. Other compressed formats and hidden files are omitted, and directory symlinks are not followed.

### Gzip logs

Open `.gz` logs directly from the file chooser, drag-and-drop, recent files or the folder browser. The archive is streamed into private temporary disk storage before indexing. The source archive stays unchanged and the full decoded log is not retained in memory. Search, highlights, the minimap, details, copy and UTF-8 export work with the decoded text.

The status bar shows **Gzip**. Hover to compare compressed and decoded sizes. Gzip files containing multiple concatenated members are read completely. Damaged or incomplete archives report a decompression error. Unchanged archives reuse the decoded data on reload. Changed archives are decompressed and reindexed, clearing obsolete bookmarks.

Live watches the original archive. Temporary disk space is reclaimed automatically when its final reader closes.

### Live updates

On by default for the active file. Native file and folder notifications trigger updates in batches of around 100 ms, with a once-per-second fallback check.

New entries immediately use your current search, date/level filters and highlight terms, including text appended to an existing multiline entry. **Pause** (⇧⌘L) freezes automatic updates and scrolling. **Resume** catches up with entries written meanwhile. Manual Reload remains available while paused (⌘R).

### Auto-scroll

On by default. Clicking an entry or scrolling up with the mouse, trackpad or scrollbar automatically suspends auto-scroll while live updates and highlighting continue. Up Arrow, Page Up and Home also suspend it.

Your reading position stays put until you choose **Jump to live** (⇧⌘J), which returns to the newest entry under your current filters and resumes auto-scroll. It also resumes Live if paused. You can still toggle auto-scroll with ⇧⌘A or the button below the log. Live append updates retain expanded rows and the selected entry.

### Rotation and truncation

Appending reindexes from the last entry. Truncation or replacement rebuilds the index and clears obsolete bookmarks and expansion state. While a rotated file is missing, Live shows **Waiting for file** and reconnects when a new file appears at the same path. It watches the selected filename. Open the new dated file to follow a Laravel daily log after midnight.

## Search and navigate

### Search

Use **Search to filter entries…** to narrow the log independently of Highlights. Changing or clearing it keeps your highlight terms and colours. Search and highlight expressions use Rust `regex` syntax when **Regex** is on. Lookaround and backreferences are not supported. For example, `timeout|refused` highlights either word in one colour.

Searches operate on individual physical lines and include stack traces. Main log rows show visible search matches with a gold highlight, using the same Regex and Case settings as the filter. Clearing the search removes its gold marks while retaining the sidebar highlight terms. Highlighting uses cached, bounded headlines so long XML and JSON entries stay quick to scroll.

### Highlights

Click **Add term** in the sidebar for each word or phrase you want coloured, for example `timeout` and `SQLSTATE`. Each row has its own colour, optional **Regex** and **Case** settings, and an enable/disable button. Highlights appear in headlines, expanded entries and the Overview, Stack trace, Context and Raw detail views.

Counts show matching entries within the current filters. **Only show highlighted entries** optionally filters by any or all enabled terms. Leave it off to retain surrounding entries.

### Matches in collapsed entries

A coloured matched-term badge appears on every entry containing a highlight, including matches in hidden context, stack traces or a clipped headline. Click it to see **Highlight matches** at the top of Overview. The excerpts centre on the first match for each enabled term, with original line numbers and highlight colours.

These excerpts can reach beyond both the 16 KiB row preview and the 16 MiB raw-view limit. Opening them holds your reading position while Live continues. Use **Jump to live** to return to following.

Each Overview excerpt has **Jump to highlight**, which opens the complete formatted **Message** view at that term. **Message**, **Context** and **Raw** offer **Previous highlight** and **Next highlight** with a match counter. Navigation follows the coloured matches in the current view, wraps at either end and switches Raw parts automatically.

### Levels

Combine severity chips to show selected levels. **All levels** clears that filter. Unclassified entries remain visible under All levels.

### Dates

Each log row shows the time, including milliseconds, with the weekday and full date underneath when a timestamp is recognised. Dates and times use the Mac’s local timezone. Hover over a timeline bar to gently enlarge it and immediately see its date/time range, entry count and error count beneath the chart.

Native tooltips show the same information, including milliseconds and the local timezone. Click a bar to focus on that interval. An outline marks the selected time window while the full timeline stays visible, so another peak remains directly clickable. The chart follows your search, highlight, level and bookmark filters without narrowing to the date filter.

Choose All time in the date filter to clear the selection, or choose a custom start and end time. Hovering keeps the chart and surrounding controls in place and respects Reduce Motion. Explicit timezone offsets are respected. Dates without an offset use the Mac's local timezone. Traditional syslog dates use the current year.

Entries without a recognised timestamp are excluded when a date filter is active.

### Timeline visibility

Use **Timeline** beside the level filters, **View → Show Timeline**, or ⇧⌘T to hide or show the chart. Lumen remembers your choice across launches. Hiding the chart leaves the date filter active and gives the log list more space.

### Minimap

The right edge of the log list shows miniature message text for the entries in your current view, a shaded viewport and a line for the selected entry. Short logs keep compact lines at the top. Large logs use a sampled overview that fits the available height.

Gold markers show main-search matches. Sidebar highlight colours mark every matching entry, including matches hidden inside collapsed bodies. Filtering, wrapping and expanding entries keep the preview, markers and viewport aligned with the table.

Click the preview to jump, click the coloured ruler to reveal the nearest matching entry, or grab and drag the shaded viewport to scroll without a jump on mouse-down. Browsing holds your reading position while Live continues. Use **Minimap** beside the level filters, **View → Show Minimap**, or ⇧⌘M to hide or show it. The preference is saved.

Marker aggregation is bounded to 2,048 buckets. Actual text previews read at most 1 KiB for each of up to 1,024 samples in the background, and scrolling reuses the cached image. Arrow/Page Up/Page Down/Home/End keys and accessibility increment/decrement actions also work when the minimap has focus.

## Read entries

### Appearance and reading

Choose **System**, **Light** or **Dark** at the bottom of the sidebar or from the View menu. The preference is saved. The sidebar and toolbar use Apple's Liquid Glass design, following system transparency and accessibility settings. Action buttons use the standard rounded macOS bordered and prominent styles.

The sidebar has a fixed width and its glass extends into the title bar. Native overlay scrollbars stay thin and fade away when idle throughout the app. Highlights use soft fills with separate, contrasting text colours. Logs and details keep solid reading backgrounds, with subtle cards and clearer stack-frame text in both themes.

Toolbar text-size buttons change the log and detail text size, and the wrapping button switches between compact and wrapped headlines.

### Multiline entries

In Laravel/Monolog logs, each dated `[date] channel.LEVEL:` header starts an entry and all following lines belong to it until the next Laravel header. This includes unindented exception endings, context and previous exceptions. Other formats use generic headline/continuation detection. Use the disclosure arrow or select a row and press Space/Left/Right.

Inline expansion previews application stack frames when available, or up to eight continuation lines. Expand/collapse state resets after a filter or file refresh.

### Merge by time

Enable **Merge same second** above the log list or **View → Merge Entries in Same Second** to combine all entries within the same calendar second into one row, ignoring milliseconds, even when messages, levels, context or stack traces differ.

Select the row, click its count badge, use its disclosure arrow or press Space to read the entries together in file order, with labelled separators showing each exact time and its signed millisecond difference from the first entry in the group. This reference stays the same across pages. Negative differences indicate entries logged out of time order.

The merged row shows the shared second, and the original millisecond timestamps remain in the reader, copy and export. Double-click opens the combined reader in a separate window, which stays on that group as you browse. JSON/XML formatting, highlights and source links work throughout the combined text.

Large groups have Previous/Next entries controls. Individual entries retain the existing 16 MiB detail limit. Copy and export keep the original entries without the reading separators. Filters apply before merging, entries without recognised timestamps remain separate, and the toggle is saved. Turning it off returns to the usual duplicate grouping.

### Duplicate groups

Identical entries at the same date and time, including milliseconds, share one row with a clickable count badge such as **(4x)** directly before the message. Click the badge to reveal the other occurrences together beneath that row, with a guide and occurrence numbers in the space before the message, plus each entry’s original timestamp.

All message text stays aligned, whether the row is grouped, ungrouped or an expanded occurrence. The compact neutral count badge changes its chevron when expanded. Click it again to collapse the group. Large counts use a short display, with the exact count in the tooltip.

Groups keep the order of their first appearance. Occurrences within each group stay in file order. **Group all** / **Expand all** above the log list and in the View menu control the full list. Toggling a group keeps its header in place and reuses the current search results without reading the log again.

Grouping requires matching recognised timestamps and compares the complete message, level, channel, context and stack trace, including content beyond the row-preview and detail limits. Entries without a recognised timestamp stay separate. Counts follow the current filters. The timeline and level totals still count every occurrence.

Live updates refresh the badges while retaining your group choices. Copying or exporting a collapsed group includes all its occurrences in file order. Expanding it lets you select individual occurrences. Export Filtered Log always includes every matching entry. The global group/expand preference is saved. Severity labels use coloured pill badges in both themes.

### Entry details

Double-click an entry to inspect it in a separate, resizable window, including when the Details pane is hidden. You can also use **Open in window** in the Details pane or ⌥⌘Return. Each window stays on its entry while you select other rows, switch files, follow live updates or close the source log.

Reopening the same entry focuses its existing window and refreshes any appended content. Copy and bookmarks target the inspected entry. Bookmarks become unavailable if its source log closes or is replaced. Text size, appearance and highlight terms update across inspectors. ⌘W closes the inspector window without closing its log.

Both the pop-out and the resizable pane below the log have **Overview**, **Message**, **Stack trace**, **Context** and **Raw** tabs. Laravel exception strings are decoded for reading, including context that starts below a multiline message. PHP fatal errors and `Next` exception chains have separate stack frames for each cause.

The first useful trace is selected initially. Command-line-only entry points keep framework frames visible. The headline excludes the appended context object. Application frames are shown first, and the stack view can show all framework frames or select previous exceptions in a chain. Context appears as formatted JSON. Raw shows the original text.

Message automatically detects and formats JSON objects, arrays and XML blocks alongside ordinary text, including multiple formats in one entry. Overview previews the detected blocks and links to the complete formatted message. For JSON log files, Message lets you switch between the decoded message field and the whole record, including metadata.

Copy preserves the original entry text. The detail limit is 16 MiB per entry. Large entries without a stack trace or highlight excerpts open directly in Message. Overview keeps a short preview linked to the complete message.

### Find in entry details

Opening a row from a filtered log automatically opens Message, highlights the main search matches and jumps to the first one, including matches in context or stack traces and across long-message parts. The popup retains the search that opened it, with the same Case and Regex settings.

Next/Previous highlight controls and ⌘G / ⇧⌘G navigate those matches. ⌘F opens a separate local find bar. Reopening the entry refreshes the captured search. If pretty formatting changes the matching text, Raw opens at the original match. You can also use the magnifying-glass button or ⌘F in a separate inspector window to open the native find bar.

Matches are highlighted as you type. ⌘G / ⇧⌘G and the find-bar arrows move between them. Overview and Stack trace open the complete Message view for searching. Message, Context, Raw and merged readers search their current text independently of the main log filter. Finds can move between parts of very long messages.

The sidebar’s existing highlight colours and Previous/Next highlight controls remain available.

### Message formatting

Syntax colours apply to JSON keys, strings, numbers and booleans, and XML tags, attributes, entities and comments. Your highlight colours take priority. Formatting preserves surrounding prose and original JSON tokens, including field order, duplicate keys and exact numbers. XML mixed content and `xml:space` preserve their original spacing.

Raw, Copy Entry and export retain the original log text. Very long unformatted lines are divided into navigable parts to keep scrolling responsive. Copy Entry still copies the complete original entry.

Detection is cached for selected entries and bounded to 64 blocks, 128 candidates, 16 Mi UTF-16 code units per block and 64 Mi code units of formatted output. Larger or unrecognised content stays available in its original form. Formatting and syntax scanning run in the background.

Readable text appears before the full syntax and source-link indexes finish. Visible paragraphs receive colours and links immediately. Prepared messages and indexes are reused when reopening entries, and changing highlights reuses the formatted text. Queued preparations are cancelled when switching entries.

Native find highlights and source links stay available while indexes finish. The native TextKit 2 reader lays out and colours paragraphs as they come into view, including syntax tokens that span lines, so large formatted payloads do not require laying out every line before reading.

### Separate trace fields

Laravel context containing a PHP backtrace in `trace`, with optional `file` and `line` fields, appears as a structured stack trace with source links. Parsed trace text moves out of the Context view, leaving the other fields available there. The Message view defaults to the complete message before the context. Choose **Whole entry** for the original record.

Standalone `<br>`, `<br/>` and `<br />` tags in prose appear as line breaks in the inspector and formatted message. JSON string values and complete XML documents keep their tags intact. Raw, Copy Entry and export preserve the source text.

### Source links

Click an underlined file reference to open VS Code at its line and optional column. Links work in log headlines, expanded previews and all entry-detail tabs, including separate inspector windows. Recognises `file.php:42`, `file.php:42:5`, `file.php(42)` and `file.php on line 42`. Quoted paths can include spaces.

Relative paths are resolved from the log folder and its parents. For a server path that is unavailable locally, choose the corresponding local source file when prompted. Lumen remembers matching folder prefixes for later links. VS Code must be installed.

Links use its [documented file URL format](https://code.visualstudio.com/docs/configure/command-line#_opening-vs-code-with-urls).

## Save and share

### Bookmarks

Mark rows and use the bookmark filter. Bookmarks are held in memory for the open file and cleared when truncation, replacement, or a same-size rewrite rebuilds it. Highlight rules and recent file paths are saved locally.

### Selection

Click for a single entry, Shift-click to select a range, or Command-click/Control-click to toggle individual entries. Keyboard selection and ⌘A also work. Right-click a selected row to copy or export the complete selection. Right-clicking an unselected row selects it first.

⌘C and ⇧⌘C copy selected entries, and **File → Export Selected Entries…** saves them as a separate `.log` file. Entries stay in file order with their complete multiline bodies and original timestamps. The status bar shows the selection count. Live appends retain the selection. Filtering, switching files and replacing or truncating a log clear it.

### Export

Exports visible entries, or just selected entries, in their original order as UTF-8 text. Newlines are normalised. IIS W3C exports include the relevant `#Fields:` declarations so the selected requests reopen with their original dates and status levels. Entries larger than the inspector limit cancel copy/export with an explanation, preventing incomplete output.

## Privacy

Lumen indexes logs locally. It remembers up to eight recent file paths, your highlight terms and source path mappings in macOS preferences. Bookmarks stay in memory. Gzip files are decoded into private temporary storage.

Copy and export preserve the original log content, including hidden stack traces and context. Check for personal information and credentials before sharing. Screenshots can include file paths and highlight terms. Opening a source link passes the file location to VS Code.

The `--check` command prints the log path and the first entry to the terminal. Use the bundled sample for diagnostics you intend to share.

## Log formats

### Web server logs

Open Apache/Nginx common or combined access logs, their standard error logs, and IIS W3C logs. Access responses use **Info** for HTTP 1xx–3xx, **Warning** for 4xx and **Error** for 5xx, so level filters and the timeline also work for requests. Error-log severity comes from the logged level. IIS reads the column order from `#Fields:` and treats its dates as UTC.

Apache/Nginx logs respect explicit offsets. Error dates without offsets use the Mac’s timezone. Folder browsing includes `access_log`, `error_log` and numbered rotations, including gzip files. Custom server formats remain readable as text but may need added parsing rules.

See the format references for [Apache](https://httpd.apache.org/docs/2.4/logs.html), [Nginx](https://nginx.org/en/docs/http/ngx_http_log_module.html), [IIS W3C](https://learn.microsoft.com/en-us/iis/configuration/system.applicationHost/log/centralW3CLogFile).

### OpenVPN logs

Recognises dates such as `[Sep 7, 2026, 11:00:04]`, including events joined by `⏎` symbols on a single physical line. Continuation text and configuration blocks stay with their dated event. Dates without an offset use the Mac’s timezone. Raw, copy and export preserve the original return symbols and content.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O | Open files |
| ⇧⌘O | Open a folder |
| ⌘W | Close the inspector window or active log |
| ⌥⌘Return | Open the selected entry in a separate window |
| ⌘F | Focus log search, or find within the active inspector window |
| ⌘G / ⇧⌘G | Next / previous match in the active log or detail search |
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

Recognises ISO 8601, bracketed Laravel/Monolog dates, Apache/Nginx access and error dates, IIS W3C fields, OpenVPN month-name dates, traditional syslog, and JSON Lines with `timestamp`, `datetime`, `time`, `@timestamp` or `date` fields. JSON severity comes from `level`, `severity` or `level_name`. Message text comes from `message` or `msg`.

After a Laravel header is detected, the file uses Laravel entry boundaries. A different format appended inside that file is treated as part of the current Laravel entry. Separate JSON Lines files still use JSON Lines parsing. Laravel levels such as `CRITICAL` keep their original labels. The **Critical+** filter includes fatal, critical, alert and emergency entries.

The engine streams the source into an in-memory offset/metadata index. The native `NSTableView` creates visible cells as required. Row text is read from disk and cached. It does not retain the entire log as strings. Memory still grows with the number of entries, filter results, and largest individual line searched. Each entry's first 16 KiB is used for headline detection and row previews. Searches scan the complete entry, including content beyond that preview limit.

Supports UTF-8, ASCII and ISO-8859-1 (Latin-1). Indexing validates the complete file as UTF-8, including bytes beyond row previews, and falls back to Latin-1 when validation fails. The status bar shows the detected encoding. Files whose bytes are valid in both encodings are read as UTF-8. Latin-1 decoding also applies to search, highlights, details, copy and UTF-8 export. ISO-8859-1 is distinct from Windows-1252. During live appends, a trailing incomplete UTF-8 character remains UTF-8 until the following bytes arrive. UTF-16 and detected binary files are rejected with an explanation. Gzip logs use the same text-encoding rules. Other compressed formats, arbitrary custom parsing profiles, persistent bookmarks, and cancellation of an already running search are not implemented.

## Launch from Terminal

From the repository root, check the compiled Swift–Rust bridge with

```sh
build/Lumen.app/Contents/MacOS/Lumen --check examples/sample.log
```

Open the bundled demonstration with

```sh
build/Lumen.app/Contents/MacOS/Lumen --demo
```

To browse a folder and select a particular log, pass both paths on launch.

```sh
build/Lumen.app/Contents/MacOS/Lumen \
  --folder /path/to/logs \
  --file /path/to/logs/application.log
```
