use chrono::{DateTime, Datelike, Local, NaiveDateTime, TimeZone};
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char, c_void};
use std::fs::{File, Metadata};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};
use std::os::unix::fs::{FileExt, MetadataExt};
use std::sync::{Arc, OnceLock};
use std::time::Instant;

const PREVIEW_LIMIT: usize = 16 * 1024;
const DETAIL_LIMIT: usize = 2 * 1024 * 1024;
const LEVELS: [&str; 7] = ["TRACE", "DEBUG", "INFO", "NOTICE", "WARN", "ERROR", "FATAL"];

#[derive(Clone)]
struct Entry {
    offset: u64,
    length: u64,
    line: u64,
    lines: u64,
    timestamp: Option<i64>,
    level: Option<usize>,
}

struct Index {
    file: File,
    path: String,
    metadata: Metadata,
    entries: Vec<Entry>,
    line_count: u64,
    elapsed_ms: u128,
    reset_bookmarks: bool,
    laravel: bool,
}

#[derive(Clone, Deserialize)]
#[serde(default)]
struct Rule {
    text: String,
    regex: bool,
    case_sensitive: bool,
    enabled: bool,
}

impl Default for Rule {
    fn default() -> Self {
        Self {
            text: String::new(),
            regex: false,
            case_sensitive: false,
            enabled: true,
        }
    }
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Query {
    rules: Vec<Rule>,
    search: String,
    search_regex: bool,
    case_sensitive: bool,
    only_matches: bool,
    match_all: bool,
    levels: Vec<String>,
    from: Option<i64>,
    to: Option<i64>,
    bookmarks: Option<Vec<usize>>,
}

struct Results {
    index: Arc<Index>,
    ids: Vec<usize>,
    matches: Vec<usize>,
    highlight_locations: Vec<(usize, Vec<HighlightLocation>)>,
    rules: Vec<(usize, Regex)>,
    rule_counts: Vec<usize>,
    elapsed_ms: u128,
}

struct HighlightLocation {
    rule: usize,
    line: u64,
    offset: u64,
    start: usize,
}

// A duplicated Unix file descriptor shares its seek position. Use positional
// reads so simultaneous searches and visible-row reads cannot move each other.
struct PositionalReader<'a> {
    file: &'a File,
    position: u64,
    end: u64,
}

impl Read for PositionalReader<'_> {
    fn read(&mut self, bytes: &mut [u8]) -> std::io::Result<usize> {
        let length = bytes
            .len()
            .min(self.end.saturating_sub(self.position) as usize);
        let amount = self.file.read_at(&mut bytes[..length], self.position)?;
        self.position += amount as u64;
        Ok(amount)
    }
}

impl Seek for PositionalReader<'_> {
    fn seek(&mut self, from: SeekFrom) -> std::io::Result<u64> {
        let next = match from {
            SeekFrom::Start(position) => position as i128,
            SeekFrom::Current(offset) => self.position as i128 + offset as i128,
            SeekFrom::End(offset) => self.end as i128 + offset as i128,
        };
        if next < 0 || next > u64::MAX as i128 {
            return Err(std::io::Error::new(
                std::io::ErrorKind::InvalidInput,
                "Invalid file position",
            ));
        }
        self.position = next as u64;
        Ok(self.position)
    }
}

fn date_pattern() -> &'static Regex {
    static PATTERN: OnceLock<Regex> = OnceLock::new();
    PATTERN.get_or_init(|| {
        Regex::new(
            r"^\[?(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?)",
        )
        .expect("valid date pattern")
    })
}

fn level_pattern() -> &'static Regex {
    static PATTERN: OnceLock<Regex> = OnceLock::new();
    PATTERN.get_or_init(|| Regex::new(r"(?i)(?:^|[\s.\[\]:])(TRACE|DEBUG|INFO|NOTICE|WARN(?:ING)?|ERR(?:OR)?|CRITICAL|FATAL|ALERT|EMERGENCY)(?:$|[\s\]:.])").expect("valid level pattern"))
}

fn laravel_pattern() -> &'static Regex {
    static PATTERN: OnceLock<Regex> = OnceLock::new();
    PATTERN.get_or_init(|| Regex::new(r"^\[(?<date>[^\]]+)\]\s+(?<channel>[^\s]+)\.(?<level>DEBUG|INFO|NOTICE|WARNING|WARN|ERROR|CRITICAL|ALERT|EMERGENCY|FATAL|TRACE):\s?(?<message>.*)").expect("valid Laravel header"))
}

fn parse_laravel_header(text: &str) -> Option<(i64, usize)> {
    laravel_pattern()
        .captures(text.trim_start_matches('\u{feff}'))
        .and_then(|capture| {
            Some((
                parse_date(&capture["date"])?,
                level_number(&capture["level"])?,
            ))
        })
}

fn parse_date(value: &str) -> Option<i64> {
    let normalised = value.replace(',', ".");
    if let Ok(date) = DateTime::parse_from_rfc3339(&normalised) {
        return Some(date.timestamp_millis());
    }
    for format in [
        "%Y-%m-%d %H:%M:%S%.f%:z",
        "%Y-%m-%d %H:%M:%S%.f%z",
        "%d/%b/%Y:%H:%M:%S %z",
    ] {
        if let Ok(date) = DateTime::parse_from_str(&normalised, format) {
            return Some(date.timestamp_millis());
        }
    }
    for format in ["%Y-%m-%d %H:%M:%S%.f", "%Y-%m-%dT%H:%M:%S%.f"] {
        if let Ok(date) = NaiveDateTime::parse_from_str(&normalised, format) {
            // Resolve ambiguous local times consistently to their earlier occurrence.
            return Local
                .from_local_datetime(&date)
                .earliest()
                .map(|date| date.timestamp_millis());
        }
    }
    None
}

fn level_number(value: &str) -> Option<usize> {
    match value.to_ascii_uppercase().as_str() {
        "TRACE" => Some(0),
        "DEBUG" => Some(1),
        "INFO" | "INFORMATION" => Some(2),
        "NOTICE" => Some(3),
        "WARN" | "WARNING" => Some(4),
        "ERROR" | "ERR" => Some(5),
        "FATAL" | "CRITICAL" | "ALERT" | "EMERGENCY" => Some(6),
        _ => None,
    }
}

fn header(text: &str) -> (Option<i64>, Option<usize>, bool) {
    let trimmed = text.trim_start_matches('\u{feff}');
    if trimmed.starts_with('{')
        && let Ok(value) = serde_json::from_str::<Value>(trimmed)
    {
        let date = ["timestamp", "datetime", "time", "@timestamp", "date"]
            .iter()
            .find_map(|key| value.get(key).and_then(Value::as_str).and_then(parse_date));
        let level = ["level", "severity", "level_name"].iter().find_map(|key| {
            value
                .get(key)
                .and_then(Value::as_str)
                .and_then(level_number)
        });
        return (date, level, true);
    }
    let date = date_pattern()
        .captures(trimmed)
        .and_then(|captures| parse_date(&captures[1]));
    let prefix: String = trimmed.chars().take(180).collect();
    let level = level_pattern()
        .captures(&prefix)
        .and_then(|captures| level_number(&captures[1]));
    if date.is_some() {
        return (date, level, true);
    }
    // Common/combined access logs contain a timezone-qualified date in brackets.
    if let Some(start) = prefix.find('[')
        && let Some(end) = prefix[start + 1..].find(']')
        && let Some(date) = parse_date(&prefix[start + 1..start + 1 + end])
    {
        return (Some(date), level, true);
    }
    // Traditional syslog omits the year; use the current local year.
    if trimmed.len() >= 15 && trimmed.is_char_boundary(15) {
        let candidate = format!("{} {}", Local::now().year(), &trimmed[..15]);
        if let Ok(date) = NaiveDateTime::parse_from_str(&candidate, "%Y %b %e %H:%M:%S") {
            return (
                Local
                    .from_local_datetime(&date)
                    .earliest()
                    .map(|date| date.timestamp_millis()),
                level,
                true,
            );
        }
    }
    // Stack traces and indented JSON stay attached to the preceding headline.
    let continuation = trimmed.starts_with(char::is_whitespace)
        || trimmed.starts_with('#')
        || trimmed.starts_with("Caused by:")
        || trimmed.starts_with("Stack trace:")
        || trimmed.starts_with("[stacktrace]")
        || trimmed.starts_with('}')
        || trimmed.starts_with(']')
        || trimmed.trim().is_empty();
    (None, level, !continuation)
}

fn build_index(path: &str, previous: Option<&Index>) -> Result<Arc<Index>, String> {
    let started = Instant::now();
    let file = File::open(path).map_err(|error| format!("Cannot open file: {error}"))?;
    let metadata = file.metadata().map_err(|error| error.to_string())?;
    if !metadata.is_file() {
        return Err("Choose a regular log or text file.".into());
    }
    let reset_bookmarks = previous.is_some_and(|old| {
        old.metadata.ino() != metadata.ino()
            || old.metadata.dev() != metadata.dev()
            || metadata.len() < old.metadata.len()
            || (metadata.len() == old.metadata.len()
                && (metadata.mtime() != old.metadata.mtime()
                    || metadata.mtime_nsec() != old.metadata.mtime_nsec()))
    });
    let mut entries = Vec::new();
    let mut offset = 0;
    let mut line_count = 0;
    let mut laravel = false;
    if let Some(old) = previous
        && old.metadata.ino() == metadata.ino()
        && old.metadata.dev() == metadata.dev()
        && metadata.len() > old.metadata.len()
    {
        entries = old.entries.clone();
        laravel = old.laravel;
        if let Some(last) = entries.pop() {
            offset = last.offset;
            line_count = last.line - 1;
        }
    }
    let mut reader = BufReader::with_capacity(
        1024 * 1024,
        PositionalReader {
            file: &file,
            position: offset,
            end: metadata.len(),
        },
    );
    let mut prefix = Vec::with_capacity(16 * 1024);
    loop {
        // Retain only a small prefix even when an individual physical line is huge.
        prefix.clear();
        let mut length = 0u64;
        loop {
            let available = reader.fill_buf().map_err(|error| error.to_string())?;
            if available.is_empty() {
                break;
            }
            let consumed = available
                .iter()
                .position(|byte| *byte == b'\n')
                .map_or(available.len(), |at| at + 1);
            let room = PREVIEW_LIMIT.saturating_sub(prefix.len());
            prefix.extend_from_slice(&available[..consumed.min(room)]);
            let newline = available[consumed - 1] == b'\n';
            reader.consume(consumed);
            length += consumed as u64;
            if newline {
                break;
            }
        }
        if length == 0 {
            break;
        }
        line_count += 1;
        let text = String::from_utf8_lossy(&prefix);
        if offset == 0
            && (prefix.starts_with(&[0xff, 0xfe])
                || prefix.starts_with(&[0xfe, 0xff])
                || prefix.contains(&0))
        {
            return Err("This file uses UTF-16 or contains binary data. Convert it to UTF-8 before opening it.".into());
        }
        let text = text.trim_end_matches(['\r', '\n']);
        let laravel_header = parse_laravel_header(text);
        laravel |= laravel_header.is_some();
        // Once a Laravel header is recognised, only another Laravel header starts
        // an entry. Exception chains, JSON context and closing quotes are bodies,
        // even when they are not indented or resemble another log format.
        let (timestamp, level, starts_entry) = if laravel {
            (
                laravel_header.map(|(date, _)| date),
                laravel_header.map(|(_, level)| level),
                laravel_header.is_some(),
            )
        } else {
            header(text)
        };
        if starts_entry || entries.is_empty() {
            entries.push(Entry {
                offset,
                length,
                line: line_count,
                lines: 1,
                timestamp,
                level,
            });
        } else if let Some(last) = entries.last_mut() {
            last.length += length;
            last.lines += 1;
        }
        offset += length;
    }
    Ok(Arc::new(Index {
        file,
        path: path.into(),
        metadata,
        entries,
        line_count,
        elapsed_ms: started.elapsed().as_millis(),
        reset_bookmarks,
        laravel,
    }))
}

fn read_entry(index: &Index, entry: &Entry, limit: usize) -> Result<String, String> {
    let mut bytes = vec![0; (entry.length.min(limit as u64)) as usize];
    let mut read = 0;
    while read < bytes.len() {
        let amount = index
            .file
            .read_at(&mut bytes[read..], entry.offset + read as u64)
            .map_err(|error| error.to_string())?;
        if amount == 0 {
            break;
        }
        read += amount;
    }
    bytes.truncate(read);
    Ok(String::from_utf8_lossy(&bytes)
        .trim_end_matches(['\n', '\r'])
        .to_string())
}

fn compile(text: &str, is_regex: bool, case_sensitive: bool) -> Result<Regex, String> {
    let pattern = if is_regex {
        text.to_string()
    } else {
        regex::escape(text)
    };
    RegexBuilder::new(&pattern)
        .case_insensitive(!case_sensitive)
        .size_limit(4 * 1024 * 1024)
        .build()
        .map_err(|error| format!("Invalid search expression: {error}"))
}

fn compile_rules(rules: &[Rule]) -> Result<Vec<(usize, Regex)>, String> {
    rules
        .iter()
        .enumerate()
        .filter(|(_, rule)| rule.enabled && !rule.text.is_empty())
        .map(|(at, rule)| {
            compile(&rule.text, rule.regex, rule.case_sensitive).map(|regex| (at, regex))
        })
        .collect()
}

fn run_query(index: Arc<Index>, query: Query) -> Result<Results, String> {
    let started = Instant::now();
    let rules = compile_rules(&query.rules)?;
    let search = if query.search.is_empty() {
        None
    } else {
        Some(compile(
            &query.search,
            query.search_regex,
            query.case_sensitive,
        )?)
    };
    let mut ids = Vec::new();
    let mut matches = Vec::new();
    let mut highlight_locations = Vec::new();
    let mut rule_counts = vec![0; query.rules.len()];
    let bookmarks = query
        .bookmarks
        .map(|values| values.into_iter().collect::<std::collections::HashSet<_>>());
    let mut reader = BufReader::with_capacity(
        1024 * 1024,
        PositionalReader {
            file: &index.file,
            position: 0,
            end: index.metadata.len(),
        },
    );
    let mut next_offset = 0;
    let mut line = Vec::new();
    for (id, entry) in index.entries.iter().enumerate() {
        if bookmarks
            .as_ref()
            .is_some_and(|values| !values.contains(&id))
        {
            continue;
        }
        if !query.levels.is_empty()
            && !entry
                .level
                .is_some_and(|level| query.levels.iter().any(|value| value == LEVELS[level]))
        {
            continue;
        }
        if query
            .from
            .is_some_and(|from| entry.timestamp.is_none_or(|date| date < from))
        {
            continue;
        }
        if query
            .to
            .is_some_and(|to| entry.timestamp.is_none_or(|date| date > to))
        {
            continue;
        }
        let mut hits: Vec<HighlightLocation> = Vec::new();
        let mut search_hit = false;
        if !rules.is_empty() || search.is_some() {
            if next_offset != entry.offset {
                reader
                    .seek(SeekFrom::Start(entry.offset))
                    .map_err(|error| error.to_string())?;
            }
            // Search every physical line, including the full body of long entries.
            // Literal/regex matches are line based, as in grep and klogg.
            let mut remaining = entry.length;
            let mut line_number = entry.line;
            while remaining > 0 {
                let line_offset = entry.offset + entry.length - remaining;
                line.clear();
                let amount = reader
                    .by_ref()
                    .take(remaining)
                    .read_until(b'\n', &mut line)
                    .map_err(|error| error.to_string())?;
                if amount == 0 {
                    break;
                }
                remaining -= amount as u64;
                let text = String::from_utf8_lossy(&line);
                for (at, regex) in &rules {
                    if !hits.iter().any(|hit| hit.rule == *at)
                        && let Some(found) = regex.find(&text)
                    {
                        hits.push(HighlightLocation {
                            rule: *at,
                            line: line_number,
                            offset: line_offset,
                            start: found.start(),
                        });
                    }
                }
                if search.as_ref().is_some_and(|regex| regex.is_match(&text)) {
                    search_hit = true;
                }
                line_number += 1;
            }
            next_offset = entry.offset + entry.length;
        }
        if search.is_some() && !search_hit {
            continue;
        }
        for hit in &hits {
            rule_counts[hit.rule] += 1;
        }
        let any = !hits.is_empty();
        if query.only_matches
            && !rules.is_empty()
            && if query.match_all {
                hits.len() != rules.len()
            } else {
                !any
            }
        {
            continue;
        }
        if any || search_hit {
            matches.push(ids.len());
        }
        if any {
            highlight_locations.push((ids.len(), hits));
        }
        ids.push(id);
    }
    Ok(Results {
        index,
        ids,
        matches,
        highlight_locations,
        rules,
        rule_counts,
        elapsed_ms: started.elapsed().as_millis(),
    })
}

fn summary(results: &Results) -> Value {
    let index = &results.index;
    let minimum = index
        .entries
        .iter()
        .filter_map(|entry| entry.timestamp)
        .min();
    let maximum = index
        .entries
        .iter()
        .filter_map(|entry| entry.timestamp)
        .max();
    let mut levels = [0usize; 8];
    let mut bins = vec![json!({"count":0,"errors":0}); 64];
    for id in &results.ids {
        let entry = &index.entries[*id];
        levels[entry.level.unwrap_or(7)] += 1;
        if let (Some(date), Some(min), Some(max)) = (entry.timestamp, minimum, maximum) {
            let bin = if max == min {
                0
            } else {
                (((date - min) as f64 / (max - min) as f64) * 64.0) as usize
            }
            .min(63);
            bins[bin]["count"] = json!(bins[bin]["count"].as_u64().unwrap_or(0) + 1);
            if entry.level.is_some_and(|level| level >= 5) {
                bins[bin]["errors"] = json!(bins[bin]["errors"].as_u64().unwrap_or(0) + 1);
            }
        }
    }
    json!({"path": index.path, "bytes": index.metadata.len(), "total": index.entries.len(),
        "lines": index.line_count, "visible": results.ids.len(), "matches": results.matches,
        "rule_counts": results.rule_counts, "levels": levels, "from": minimum, "to": maximum,
        "bins": bins, "index_ms": index.elapsed_ms, "query_ms": results.elapsed_ms,
        "reset_bookmarks": index.reset_bookmarks, "format": if index.laravel { "Laravel" } else { "Auto" }})
}

#[derive(Serialize)]
struct Highlight {
    start: usize,
    length: usize,
    rule: usize,
}

fn text_highlights(results: &Results, text: &str) -> Vec<Highlight> {
    highlights_with_rules(&results.rules, text)
}

fn highlights_with_rules(rules: &[(usize, Regex)], text: &str) -> Vec<Highlight> {
    let mut highlights = Vec::new();
    for (rule, pattern) in rules {
        let mut previous_end = 0;
        let mut utf16_offset = 0;
        for found in pattern.find_iter(text).take(1000) {
            let start = utf16_offset + text[previous_end..found.start()].encode_utf16().count();
            let length = text[found.start()..found.end()].encode_utf16().count();
            if length > 0 {
                highlights.push(Highlight {
                    start,
                    length,
                    rule: *rule,
                });
            }
            previous_end = found.end();
            utf16_offset = start + length;
        }
    }
    highlights
}

fn entry_highlights(results: &Results, at: usize) -> &[HighlightLocation] {
    results
        .highlight_locations
        .binary_search_by_key(&at, |(position, _)| *position)
        .map(|index| results.highlight_locations[index].1.as_slice())
        .unwrap_or(&[])
}

// Keep offsets in query results, then read matching lines only when an entry
// is opened. A match after the headline or detail limit stays discoverable
// without retaining complete entry text in memory.
fn highlight_previews(results: &Results, at: usize, entry: &Entry) -> Result<Vec<Value>, String> {
    let mut previews = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let mut previous_offset = None;
    let mut text = String::new();
    let mut highlights = Vec::new();
    for location in entry_highlights(results, at) {
        if previous_offset != Some(location.offset) {
            let reader = PositionalReader {
                file: &results.index.file,
                position: location.offset,
                end: entry.offset + entry.length,
            };
            let mut bytes = Vec::new();
            BufReader::new(reader)
                .read_until(b'\n', &mut bytes)
                .map_err(|error| error.to_string())?;
            text = String::from_utf8_lossy(&bytes).into_owned();
            highlights = text_highlights(results, &text);
            previous_offset = Some(location.offset);
        }
        let anchor = location.start.min(text.len());
        if !text.is_char_boundary(anchor) {
            continue;
        }
        let begin = text[..anchor]
            .char_indices()
            .rev()
            .nth(48)
            .map_or(0, |(index, _)| index);
        let end = text[begin..]
            .char_indices()
            .nth(220)
            .map_or(text.len(), |(index, _)| begin + index);
        if !seen.insert((location.offset, begin, end)) {
            continue;
        }
        let excerpt = text[begin..end].trim_end_matches(['\r', '\n']);
        let prefix = if begin > 0 { "…" } else { "" };
        let suffix = if end < text.trim_end_matches(['\r', '\n']).len() {
            "…"
        } else {
            ""
        };
        let start_utf16 = text[..begin].encode_utf16().count();
        let end_utf16 = start_utf16 + excerpt.encode_utf16().count();
        let spans: Vec<Highlight> = highlights
            .iter()
            .filter_map(|highlight| {
                let start = highlight.start.max(start_utf16);
                let end = (highlight.start + highlight.length).min(end_utf16);
                (end > start).then_some(Highlight {
                    start: start - start_utf16 + prefix.encode_utf16().count(),
                    length: end.saturating_sub(start),
                    rule: highlight.rule,
                })
            })
            .collect();
        previews.push(json!({"line":location.line,"start":begin,
            "text":format!("{prefix}{excerpt}{suffix}"),"highlights":spans}));
    }
    Ok(previews)
}

#[derive(Serialize)]
struct StackFrame {
    number: usize,
    file: String,
    line: Option<u64>,
    call: String,
    application: bool,
}

#[derive(Serialize)]
struct ExceptionInfo {
    class_name: String,
    message: String,
    location: Option<String>,
    frames: Vec<StackFrame>,
}

// Monolog's allowInlineLineBreaks writes literal newlines inside the exception
// JSON string. Escape only JSON control characters inside quoted values before
// decoding; preserve the original bytes in the raw view and export.
fn decode_monolog_context(text: &str) -> Option<Value> {
    let mut escaped_json = String::with_capacity(text.len());
    let mut quoted = false;
    let mut escaped = false;
    for character in text.chars() {
        if quoted && !escaped {
            match character {
                '\n' => {
                    escaped_json.push_str("\\n");
                    continue;
                }
                '\r' => {
                    escaped_json.push_str("\\r");
                    continue;
                }
                '\t' => {
                    escaped_json.push_str("\\t");
                    continue;
                }
                _ => {}
            }
        }
        if character == '"' && !escaped {
            quoted = !quoted;
        }
        escaped = character == '\\' && !escaped;
        escaped_json.push(character);
    }
    serde_json::from_str(&escaped_json).ok()
}

fn exception_sections(text: &str) -> Vec<ExceptionInfo> {
    static FRAME: OnceLock<Regex> = OnceLock::new();
    let frame_pattern = FRAME.get_or_init(|| {
        Regex::new(r"^#(?<number>\d+) (?<file>.+?)\((?<line>\d+)\): (?<call>.*)$")
            .expect("valid stack frame")
    });
    text.split("[previous exception]")
        .map(|section| {
            let section = section.trim();
            let headline = section.lines().next().unwrap_or(section);
            let headline = headline.strip_prefix("[object] (").unwrap_or(headline);
            let (class_name, message) =
                if let Some((class_name, rest)) = headline.split_once("(code:") {
                    (
                        class_name.trim().to_string(),
                        rest.split_once("): ")
                            .map_or(rest, |(_, text)| text)
                            .trim_end_matches(')')
                            .to_string(),
                    )
                } else {
                    ("Exception".to_string(), headline.to_string())
                };
            let (message, location) = message
                .rsplit_once(" at ")
                .map_or((message.clone(), None), |(message, location)| {
                    (message.to_string(), Some(location.to_string()))
                });
            let frames = section
                .lines()
                .filter(|line| line.starts_with('#'))
                .map(|line| {
                    if let Some(capture) = frame_pattern.captures(line) {
                        let file = capture["file"].to_string();
                        StackFrame {
                            number: capture["number"].parse().unwrap_or(0),
                            application: !file.contains("/vendor/") && !file.contains("/Herd.app/"),
                            file,
                            line: capture["line"].parse().ok(),
                            call: capture["call"].to_string(),
                        }
                    } else {
                        let (number, call) = line
                            .trim_start_matches('#')
                            .split_once(' ')
                            .unwrap_or(("0", line));
                        StackFrame {
                            number: number.parse().unwrap_or(0),
                            file: String::new(),
                            line: None,
                            call: call.to_string(),
                            application: false,
                        }
                    }
                })
                .collect();
            ExceptionInfo {
                class_name,
                message,
                location,
                frames,
            }
        })
        .collect()
}

fn row(results: &Results, at: usize, detail: bool) -> Result<Value, String> {
    let id = *results.ids.get(at).ok_or("Entry no longer available")?;
    let entry = &results.index.entries[id];
    let limit = if detail { DETAIL_LIMIT } else { PREVIEW_LIMIT };
    let raw = read_entry(&results.index, entry, limit)?;
    let first = raw.lines().next().unwrap_or("");
    let mut message = first.to_string();
    let mut channel = None;
    let mut original_level = None;
    let mut context = None;
    let mut exceptions = Vec::new();
    if let Some(found) = date_pattern().find(first) {
        message = first[found.end()..]
            .trim_start_matches([']', ' ', '\t'])
            .to_string();
    }
    if let Some(found) = level_pattern().find(&message)
        && found.start() < 40
    {
        message = message[found.end()..]
            .trim_start_matches([':', ' '])
            .to_string();
    }
    if let Ok(value) = serde_json::from_str::<Value>(first)
        && let Some(text) = value
            .get("message")
            .or_else(|| value.get("msg"))
            .and_then(Value::as_str)
    {
        message = text.into();
    }
    if let Some(capture) = laravel_pattern().captures(first) {
        channel = Some(capture["channel"].to_string());
        original_level = Some(capture["level"].to_string());
        let value = capture.name("message").expect("message capture");
        message = value.as_str().to_string();
        static CONTEXT: OnceLock<Regex> = OnceLock::new();
        let pattern = CONTEXT.get_or_init(|| {
            Regex::new(r#" \{(?:"[^"]+"\s*:|\s*\})"#).expect("valid context prefix")
        });
        if let Some(start) = pattern.find(value.as_str()) {
            message = value.as_str()[..start.start()].to_string();
            if detail {
                context = decode_monolog_context(&raw[value.start() + start.start() + 1..]);
                if let Some(Value::Object(values)) = context.as_mut()
                    && let Some(exception) = values.remove("exception")
                {
                    if let Some(text) = exception.as_str() {
                        exceptions = exception_sections(text);
                    } else {
                        values.insert("exception".to_string(), exception);
                    }
                }
            }
        }
    }
    let target = if detail { &raw } else { &message };
    let context_json = context
        .as_ref()
        .map(|value| serde_json::to_string_pretty(value).unwrap_or_default());
    let highlights = text_highlights(results, target);
    let matching_rules: Vec<usize> = entry_highlights(results, at)
        .iter()
        .map(|hit| hit.rule)
        .collect();
    let match_previews = if detail {
        highlight_previews(results, at, entry)?
    } else {
        Vec::new()
    };
    Ok(
        json!({"id":id,"line":entry.line,"lines":entry.lines,"timestamp":entry.timestamp,
        "level":original_level.unwrap_or_else(|| entry.level.map(|level| LEVELS[level]).unwrap_or("TEXT").to_string()), "message":message,
        "channel":channel,"context":context,"context_json":context_json,"exceptions":exceptions,
        "raw":if detail { raw.as_str() } else { "" }, "preview":raw.lines().skip(1).take(8).collect::<Vec<_>>().join("\n"),
        "bytes":entry.length,"truncated":entry.length > limit as u64,"highlights":highlights,
        "matching_rules":matching_rules,"match_previews":match_previews}),
    )
}

fn owned_json(value: Value) -> *mut c_char {
    CString::new(value.to_string())
        .expect("JSON has no raw NUL")
        .into_raw()
}

unsafe fn input<'a>(value: *const c_char) -> Result<&'a str, String> {
    if value.is_null() {
        return Err("Missing input".into());
    }
    unsafe { CStr::from_ptr(value) }
        .to_str()
        .map_err(|error| error.to_string())
}

unsafe fn fail(error: *mut *mut c_char, message: String) {
    if !error.is_null() {
        unsafe {
            *error = owned_json(json!({"error":message}));
        }
    }
}

// The caller retains each opaque handle until all calls using it have returned.
// Index and Results are immutable and can safely be read on different threads.
/// # Safety
/// `path` must be a valid NUL-terminated string. Non-null `error` must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_open(path: *const c_char, error: *mut *mut c_char) -> *mut c_void {
    match unsafe { input(path) }.and_then(|path| build_index(path, None)) {
        Ok(index) => Box::into_raw(Box::new(index)).cast(),
        Err(message) => {
            unsafe {
                fail(error, message);
            }
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `handle` must be a live index handle. Non-null `error` must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_refresh(
    handle: *const c_void,
    error: *mut *mut c_char,
) -> *mut c_void {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let index = unsafe { &*handle.cast::<Arc<Index>>() };
    match build_index(&index.path, Some(index)) {
        Ok(index) => Box::into_raw(Box::new(index)).cast(),
        Err(message) => {
            unsafe {
                fail(error, message);
            }
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `handle` must be a live index, `config` a NUL-terminated string, and non-null
/// `error` writable. Retain the index until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_query(
    handle: *const c_void,
    config: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_void {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let index = unsafe { &*handle.cast::<Arc<Index>>() };
    let result = unsafe { input(config) }
        .and_then(|text| serde_json::from_str::<Query>(text).map_err(|error| error.to_string()))
        .and_then(|query| run_query(Arc::clone(index), query));
    match result {
        Ok(results) => Box::into_raw(Box::new(results)).cast(),
        Err(message) => {
            unsafe {
                fail(error, message);
            }
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_summary(handle: *const c_void) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!({"error":"Missing results"}));
    }
    owned_json(summary(unsafe { &*handle.cast::<Results>() }))
}

/// # Safety
/// `config` must be a valid NUL-terminated JSON query. Non-null `error` must be
/// writable. Free the returned handle with lumen_free_highlighter.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_create_highlighter(
    config: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_void {
    let result = unsafe { input(config) }
        .and_then(|text| serde_json::from_str::<Query>(text).map_err(|error| error.to_string()))
        .and_then(|query| compile_rules(&query.rules));
    match result {
        Ok(rules) => Box::into_raw(Box::new(rules)).cast(),
        Err(message) => {
            unsafe { fail(error, message) };
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `handle` must remain a live highlighter and `text` a valid NUL-terminated
/// string until this call returns. Free the returned string with lumen_free_string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_highlighter_text(
    handle: *const c_void,
    text: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!([]));
    }
    let rules = unsafe { &*handle.cast::<Vec<(usize, Regex)>>() };
    let highlights = unsafe { input(text) }
        .map(|text| highlights_with_rules(rules, text))
        .unwrap_or_default();
    owned_json(json!(highlights))
}

/// # Safety
/// Pass a live highlighter handle at most once, after all calls using it return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_free_highlighter(handle: *mut c_void) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Vec<(usize, Regex)>>()) });
    }
}

/// # Safety
/// `handle` must remain a live results handle and `text` a valid NUL-terminated
/// string until this call returns. Free the returned string with lumen_free_string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_highlight_text(
    handle: *const c_void,
    text: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!([]));
    }
    let results = unsafe { &*handle.cast::<Results>() };
    let highlights = unsafe { input(text) }
        .map(|text| text_highlights(results, text))
        .unwrap_or_default();
    owned_json(json!(highlights))
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_row(handle: *const c_void, at: usize, detail: bool) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!({"error":"Missing results"}));
    }
    owned_json(
        row(unsafe { &*handle.cast::<Results>() }, at, detail)
            .unwrap_or_else(|error| json!({"error":error})),
    )
}

/// # Safety
/// Pass a live index handle at most once, after all calls using it have returned.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_free_index(handle: *mut c_void) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Arc<Index>>()) });
    }
}

/// # Safety
/// Pass a live results handle at most once, after all calls using it have returned.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_free_results(handle: *mut c_void) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Results>()) });
    }
}

/// # Safety
/// Pass an unfreed string returned by this library, at most once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_free_string(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}
