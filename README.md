<h1 align="center">Lumen</h1>

<p align="center">
  A native macOS log viewer for following live files and tracing errors across requests.
</p>

<p align="center">
  <strong><a href="https://github.com/AshPowell/Lumen/releases/latest/download/Lumen-macOS-universal.zip">Download for Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/AshPowell/Lumen/releases">Release notes</a>
  &nbsp; · &nbsp; <a href="docs/guide.md">User guide</a>
  &nbsp; · &nbsp; <a href="docs/guide.md#shortcuts">Keyboard shortcuts</a>
</p>

<p align="center">macOS 26 or later &nbsp; · &nbsp; Apple silicon and Intel</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/lumen-dark.png">
  <img src="docs/images/lumen-light.png" alt="Lumen showing a payment gateway timeout in the sample Laravel log, with coloured highlights, a timeline and the entry inspector." width="100%">
</picture>

## Try Lumen

1. [Download the universal ZIP](https://github.com/AshPowell/Lumen/releases/latest/download/Lumen-macOS-universal.zip), unzip it and drag **Lumen** to **Applications**.
2. Open Lumen and choose **Explore a sample**, or drop a log file or folder into the window.
3. Press **⌘F** and search for `pay_8e3b` in the sample. Six entries tell the story of a failed payment and its successful retry. Double-click the timeout to inspect its stack trace.

> [!NOTE]
> The app is ad hoc signed and hasn't been notarised by Apple. If macOS blocks it, review [Apple’s first-open guidance](https://support.apple.com/en-gb/guide/mac-help/mh40616/mac). Only use **System Settings → Privacy & Security → Open Anyway** if you trust the download.

## Investigate a log

- **Find the incident.** Click a spike in the timeline to narrow the time range. Combine severity filters with text or regex search, including matches inside collapsed stack traces.
- **Keep the surrounding lines.** Highlight request IDs, exceptions and hostnames in different colours. Use the minimap to jump between matches without filtering out other events.
- **Read the full entry.** Inspect formatted JSON, XML, Laravel context and stack frames alongside the raw text. Click a source link to open the matching line in VS Code.
- **Follow a live file.** Scroll back to read while new entries arrive. Press **⇧⌘J** to catch up. Lumen reconnects when a rotated file reappears at the same path.
- **Share the relevant entries.** Bookmark rows as you go, then copy a selection or export the filtered log with its original timestamps and multiline messages.

## Supported logs

| Source | What Lumen recognises |
| --- | --- |
| Laravel and Monolog | Channels, severity, multiline exceptions, PHP stack traces and context |
| JSON Lines and NDJSON | Timestamp, severity and message fields |
| Apache, Nginx and IIS | Access and error logs, HTTP status codes and IIS W3C fields |
| Syslog, OpenVPN and plain text | Common timestamps, event boundaries and continuation lines |

Open gzip archives directly, including rotated files like `app.log.1.gz`. Lumen indexes files locally and reads rows as you scroll. It supports UTF-8, ASCII and Latin-1. See the [user guide](docs/guide.md#parsing-and-performance) for format details and limits.

## Privacy

Lumen processes logs on your Mac. It saves recent file paths, highlight terms and source mappings in local preferences. Copies and exports include the original log text, even when details are collapsed. [Check what’s included before sharing](docs/guide.md#privacy).

## Build from source

Use the macOS 26 SDK, Swift 6.2 or newer and a Rust toolchain with edition 2024 support. Run these commands from the repository root.

```sh
cargo fetch --locked --manifest-path engine/Cargo.toml
zsh scripts/build.sh
open build/Lumen.app
```

The SwiftUI and AppKit interface links directly to the Rust engine.
