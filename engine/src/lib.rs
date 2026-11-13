use chrono::{DateTime, Datelike, Local, NaiveDateTime, TimeZone};
use flate2::bufread::MultiGzDecoder;
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, CString, c_char, c_void};
use std::fs::{File, Metadata};
use std::hash::{DefaultHasher, Hasher};
use std::io::{BufRead, BufReader, Cursor, Read, Seek, SeekFrom};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{FileExt, MetadataExt};
use std::sync::{Arc, OnceLock};
use std::time::Instant;

const PREVIEW_LIMIT: usize = 16 * 1024;
const DETAIL_LIMIT: usize = 16 * 1024 * 1024;
const MINIMAP_BINS: usize = 2048;
const LEVELS: [&str; 7] = ["TRACE", "DEBUG", "INFO", "NOTICE", "WARN", "ERROR", "FATAL"];

#[derive(Clone)]
struct Entry {
    offset: u64,
    length: u64,
    line: u64,
    lines: u64,
    timestamp: Option<i64>,
    level: Option<usize>,
    group_hash: OnceLock<u64>,
}

#[derive(Clone, Copy, PartialEq)]
enum Encoding {
    Utf8,
    Latin1,
}

impl Encoding {
    fn name(self) -> &'static str {
        match self {
            Self::Utf8 => "UTF-8",
            Self::Latin1 => "ISO-8859-1",
        }
    }

    fn decode(self, bytes: &[u8]) -> Cow<'_, str> {
        match self {
            Self::Utf8 => String::from_utf8_lossy(bytes),
            Self::Latin1 if bytes.is_ascii() => String::from_utf8_lossy(bytes),
            Self::Latin1 => Cow::Owned(bytes.iter().map(|byte| char::from(*byte)).collect()),
        }
    }
}

// Validate every byte while indexing, including text beyond row previews, and
// retain only an incomplete UTF-8 character between buffered reads.
#[derive(Default)]
struct Utf8Validator {
    tail: Vec<u8>,
    invalid: bool,
}

impl Utf8Validator {
    fn feed(&mut self, mut bytes: &[u8]) {
        if self.invalid {
            return;
        }
        if !self.tail.is_empty() {
            let needed = self.tail[0].leading_ones() as usize - self.tail.len();
            let amount = needed.min(bytes.len());
            self.tail.extend_from_slice(&bytes[..amount]);
            bytes = &bytes[amount..];
            if amount < needed {
                return;
            }
            if std::str::from_utf8(&self.tail).is_err() {
                self.invalid = true;
                return;
            }
            self.tail.clear();
        }
        if let Err(error) = std::str::from_utf8(bytes) {
            if error.error_len().is_some() {
                self.invalid = true;
            } else {
                self.tail.extend_from_slice(&bytes[error.valid_up_to()..]);
            }
        }
    }
}

#[derive(Clone, Default, Serialize)]
struct MinimapBin {
    search: bool,
    highlights: u8,
}

fn minimap_bin(row: usize, rows: usize, bins: usize) -> usize {
    ((row as u128 * bins as u128 / rows.max(1) as u128) as usize).min(bins.saturating_sub(1))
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
    openvpn: bool,
    w3c_fields: Vec<String>,
    w3c_headers: Vec<(u64, String)>,
    encoding: Encoding,
    source_metadata: Metadata,
    gzip: bool,
}

struct LogSource {
    file: File,
    metadata: Metadata,
    original: Metadata,
    gzip: bool,
    reused: bool,
}

fn same_file_version(left: &Metadata, right: &Metadata) -> bool {
    left.ino() == right.ino()
        && left.dev() == right.dev()
        && left.len() == right.len()
        && left.mtime() == right.mtime()
        && left.mtime_nsec() == right.mtime_nsec()
}

fn temporary_log() -> Result<File, String> {
    let path = std::env::temp_dir().join("lumen-gzip-XXXXXX");
    let mut template = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| "The temporary folder path is invalid.".to_string())?
        .into_bytes_with_nul();
    // mkstemp creates a private file and replaces only the six X characters.
    // The buffer is writable and NUL-terminated for the duration of this call.
    let descriptor = unsafe { libc::mkstemp(template.as_mut_ptr().cast()) };
    if descriptor < 0 {
        return Err(format!(
            "Cannot create temporary log storage: {}",
            std::io::Error::last_os_error()
        ));
    }
    // Ownership of this new descriptor transfers to File, including on errors.
    let file = unsafe { File::from_raw_fd(descriptor) };
    // Unlink immediately: the data remains available through open descriptors
    // and the operating system reclaims it after the final reader closes.
    if unsafe { libc::unlink(template.as_ptr().cast()) } != 0 {
        return Err(format!(
            "Cannot prepare temporary log storage: {}",
            std::io::Error::last_os_error()
        ));
    }
    if unsafe { libc::fcntl(file.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) } == -1 {
        return Err(format!(
            "Cannot prepare temporary log storage: {}",
            std::io::Error::last_os_error()
        ));
    }
    Ok(file)
}

fn open_source(path: &str, previous: Option<&Index>) -> Result<LogSource, String> {
    let source = File::open(path).map_err(|error| format!("Cannot open file: {error}"))?;
    let original = source.metadata().map_err(|error| error.to_string())?;
    if !original.is_file() {
        return Err("Choose a regular log or text file.".into());
    }
    let mut magic = [0; 2];
    let amount = source
        .read_at(&mut magic, 0)
        .map_err(|error| error.to_string())?;
    let gzip = (amount == 2 && magic == [0x1f, 0x8b])
        || std::path::Path::new(path)
            .extension()
            .is_some_and(|extension| extension.eq_ignore_ascii_case("gz"));
    if gzip {
        if let Some(old) = previous
            && old.gzip
            && same_file_version(&old.source_metadata, &original)
        {
            return Ok(LogSource {
                file: old.file.try_clone().map_err(|error| error.to_string())?,
                metadata: old.metadata.clone(),
                original,
                gzip,
                reused: true,
            });
        }
        let mut file = temporary_log()?;
        let reader = BufReader::with_capacity(
            1024 * 1024,
            PositionalReader {
                file: &source,
                position: 0,
                end: original.len(),
            },
        );
        let mut decoder = MultiGzDecoder::new(reader);
        std::io::copy(&mut decoder, &mut file)
            .map_err(|error| format!("Cannot decompress this gzip log: {error}. The archive may be damaged or incomplete."))?;
        let metadata = file.metadata().map_err(|error| error.to_string())?;
        return Ok(LogSource {
            file,
            metadata,
            original,
            gzip,
            reused: false,
        });
    }
    Ok(LogSource {
        file: source,
        metadata: original.clone(),
        original,
        gzip,
        reused: false,
    })
}

#[derive(Clone, Deserialize)]
#[serde(default)]
struct Rule {
    text: String,
    regex: bool,
    case_sensitive: bool,
    enabled: bool,
    colour: usize,
}

impl Default for Rule {
    fn default() -> Self {
        Self {
            text: String::new(),
            regex: false,
            case_sensitive: false,
            enabled: true,
            colour: 0,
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
    group_duplicates: bool,
    merge_same_time: bool,
    groups_expanded: bool,
    expanded_groups: Vec<usize>,
}

#[derive(Clone)]
struct Results {
    index: Arc<Index>,
    ids: Vec<usize>,
    visible: Vec<usize>,
    positions: Vec<usize>,
    group_heads: Vec<usize>,
    group_counts: Vec<usize>,
    group_ordinals: Vec<usize>,
    open_groups: HashSet<usize>,
    merge_same_time: bool,
    matches: Vec<usize>,
    group_matching_rules: HashMap<usize, Vec<usize>>,
    highlight_locations: Vec<(usize, Vec<HighlightLocation>)>,
    rules: Vec<(usize, Regex)>,
    rule_counts: Vec<usize>,
    elapsed_ms: u128,
    minimap: Vec<MinimapBin>,
    search: Option<Regex>,
    rule_colours: Vec<usize>,
}

#[derive(Clone)]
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
            r"^\[?(\d{4}[-/]\d{2}[-/]\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?)",
        )
        .expect("valid date pattern")
    })
}

fn level_pattern() -> &'static Regex {
    static PATTERN: OnceLock<Regex> = OnceLock::new();
    PATTERN.get_or_init(|| Regex::new(r"(?i)(?:^|[\s.\[\]:])(TRACE|DEBUG|INFO|NOTICE|WARN(?:ING)?|ERR(?:OR)?|CRIT(?:ICAL)?|FATAL|ALERT|EMERG(?:ENCY)?)(?:$|[\s\]:.])").expect("valid level pattern"))
}

fn openvpn_pattern() -> &'static Regex {
    static PATTERN: OnceLock<Regex> = OnceLock::new();
    PATTERN.get_or_init(|| {
        Regex::new(r"^\[(?<date>[A-Z][a-z]{2} +\d{1,2}, \d{4}, \d{2}:\d{2}:\d{2}(?:[.,]\d+)?)\]\s?")
            .expect("valid OpenVPN header")
    })
}

fn log_prefix(text: &str) -> &str {
    text.trim_start_matches(['\u{feff}', '⏎'])
}

fn parse_openvpn_header(text: &str) -> Option<i64> {
    openvpn_pattern()
        .captures(log_prefix(text))
        .and_then(|capture| parse_date(&capture["date"]))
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
    if let Ok(date) = NaiveDateTime::parse_from_str(value, "%b %e, %Y, %H:%M:%S%.f") {
        return Local
            .from_local_datetime(&date)
            .earliest()
            .map(|date| date.timestamp_millis());
    }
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
    for format in [
        "%Y-%m-%d %H:%M:%S%.f",
        "%Y-%m-%dT%H:%M:%S%.f",
        "%Y/%m/%d %H:%M:%S%.f",
        "%a %b %e %H:%M:%S%.f %Y",
    ] {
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
        "FATAL" | "CRIT" | "CRITICAL" | "ALERT" | "EMERG" | "EMERGENCY" => Some(6),
        _ => None,
    }
}

fn http_level(status: &str) -> Option<usize> {
    match status.parse::<u16>().ok()? {
        100..=399 => Some(2),
        400..=499 => Some(4),
        500..=599 => Some(5),
        _ => None,
    }
}

fn w3c_header(text: &str, fields: &mut Vec<String>) -> Option<(Option<i64>, Option<usize>, bool)> {
    if let Some(columns) = text.strip_prefix("#Fields:") {
        *fields = columns.split_whitespace().map(str::to_string).collect();
        return Some((None, None, true));
    }
    if text.starts_with('#')
        && (!fields.is_empty()
            || text.starts_with("#Software:")
            || text.starts_with("#Version:")
            || text.starts_with("#Date:"))
    {
        return Some((None, None, true));
    }
    if fields.is_empty() {
        return None;
    }
    let values: Vec<_> = text.split_whitespace().take(fields.len() + 1).collect();
    if values.len() != fields.len() {
        return None;
    }
    let field = |name| {
        fields
            .iter()
            .position(|column| column == name)
            .map(|at| values[at])
    };
    // IIS W3C dates are UTC, regardless of the machine's local timezone.
    let timestamp = field("date").zip(field("time")).and_then(|(date, time)| {
        NaiveDateTime::parse_from_str(&format!("{date} {time}"), "%Y-%m-%d %H:%M:%S%.f")
            .ok()
            .map(|date| date.and_utc().timestamp_millis())
    });
    Some((timestamp, field("sc-status").and_then(http_level), true))
}

fn header(text: &str) -> (Option<i64>, Option<usize>, bool) {
    let trimmed = log_prefix(text);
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
    if let Some(date) = parse_openvpn_header(trimmed) {
        return (Some(date), level, true);
    }
    if date.is_some() {
        return (date, level, true);
    }
    // Common/combined access logs contain a timezone-qualified date in brackets.
    if let Some(start) = prefix.find('[')
        && let Some(end) = prefix[start + 1..].find(']')
        && let Some(date) = parse_date(&prefix[start + 1..start + 1 + end])
    {
        let remainder = &trimmed[start + 1 + end + 1..];
        static STATUS: OnceLock<Regex> = OnceLock::new();
        let status = STATUS.get_or_init(|| {
            Regex::new(r#"^\s+"(?:[^"\\]|\\.)*"\s+([1-5]\d{2})(?:\s|$)"#)
                .expect("valid access status")
        });
        let level = status
            .captures(remainder)
            .and_then(|capture| http_level(&capture[1]))
            .or(level);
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
    let mut index = build_index_encoded(path, previous, None, open_source(path, previous)?)?;
    Arc::get_mut(&mut index).unwrap().elapsed_ms = started.elapsed().as_millis();
    Ok(index)
}

fn build_index_encoded(
    path: &str,
    previous: Option<&Index>,
    forced: Option<Encoding>,
    source: LogSource,
) -> Result<Arc<Index>, String> {
    let started = Instant::now();
    let LogSource {
        file,
        metadata,
        original: source_metadata,
        gzip,
        reused,
    } = source;
    if reused && let Some(old) = previous {
        return Ok(Arc::new(Index {
            file,
            path: path.into(),
            metadata,
            entries: old.entries.clone(),
            line_count: old.line_count,
            elapsed_ms: started.elapsed().as_millis(),
            reset_bookmarks: false,
            laravel: old.laravel,
            openvpn: old.openvpn,
            w3c_fields: old.w3c_fields.clone(),
            w3c_headers: old.w3c_headers.clone(),
            encoding: old.encoding,
            source_metadata,
            gzip,
        }));
    }
    let appending = previous.is_some_and(|old| {
        !gzip
            && !old.gzip
            && old.metadata.ino() == metadata.ino()
            && old.metadata.dev() == metadata.dev()
            && metadata.len() > old.metadata.len()
    });
    let encoding = forced.unwrap_or_else(|| {
        if appending {
            previous.unwrap().encoding
        } else {
            Encoding::Utf8
        }
    });
    let reset_bookmarks = previous.is_some_and(|old| {
        old.encoding != encoding
            || old.metadata.ino() != metadata.ino()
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
    let mut openvpn = false;
    let mut w3c_fields = Vec::new();
    let mut w3c_headers = Vec::new();
    if let Some(old) = previous
        && appending
        && old.encoding == encoding
    {
        entries = old.entries.clone();
        laravel = old.laravel;
        openvpn = old.openvpn;
        w3c_fields = old.w3c_fields.clone();
        w3c_headers = old.w3c_headers.clone();
        if let Some(last) = entries.pop() {
            offset = last.offset;
            line_count = last.line - 1;
        }
        w3c_headers.retain(|(start, _)| *start < offset);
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
    let mut validator = Utf8Validator::default();
    let mut pending = Vec::new();
    let mut current_line = line_count + 1;
    loop {
        // Retain only a small prefix even when an individual physical line is huge.
        prefix.clear();
        let mut length = 0u64;
        let mut newline = false;
        if !pending.is_empty() {
            prefix.extend_from_slice(&pending);
            validator.feed(&pending);
            length += pending.len() as u64;
            pending.clear();
        }
        loop {
            let available = reader.fill_buf().map_err(|error| error.to_string())?;
            if available.is_empty() {
                break;
            }
            let boundary = available
                .iter()
                .position(|byte| *byte == b'\n' || (encoding == Encoding::Utf8 && *byte == 0xe2));
            if boundary == Some(0) && available[0] == 0xe2 {
                let split = openvpn || parse_openvpn_header(&encoding.decode(&prefix)).is_some();
                let mut marker = Vec::with_capacity(4);
                // Read this short delimiter across buffer boundaries without
                // retaining a complete physical line or changing source offsets.
                for expected in if split {
                    b"\xe2\x8f\x8e[".as_slice()
                } else {
                    b"\xe2".as_slice()
                } {
                    let bytes = reader.fill_buf().map_err(|error| error.to_string())?;
                    if bytes.first() != Some(expected) {
                        break;
                    }
                    marker.push(*expected);
                    reader.consume(1);
                }
                if marker.len() == 4 && length > 0 {
                    pending = marker;
                    break;
                }
                let room = PREVIEW_LIMIT.saturating_sub(prefix.len());
                prefix.extend_from_slice(&marker[..marker.len().min(room)]);
                validator.feed(&marker);
                length += marker.len() as u64;
                continue;
            }
            let consumed = boundary.map_or(available.len(), |at| {
                if available[at] == b'\n' { at + 1 } else { at }
            });
            let room = PREVIEW_LIMIT.saturating_sub(prefix.len());
            prefix.extend_from_slice(&available[..consumed.min(room)]);
            if encoding == Encoding::Utf8 {
                validator.feed(&available[..consumed]);
            }
            newline = available[consumed - 1] == b'\n';
            reader.consume(consumed);
            length += consumed as u64;
            if newline {
                break;
            }
        }
        if length == 0 {
            break;
        }
        line_count = current_line;
        let text = encoding.decode(&prefix);
        if offset == 0 {
            if prefix.starts_with(&[0xff, 0xfe]) || prefix.starts_with(&[0xfe, 0xff]) {
                return Err("This text log uses UTF-16, which is not supported yet. Convert it to UTF-8 before opening it.".into());
            }
            if prefix.contains(&0) {
                return Err("This file contains binary data. Open a text log or a gzip-compressed text log.".into());
            }
        }
        let text = text.trim_end_matches(['\r', '\n']);
        let laravel_header = parse_laravel_header(text);
        laravel |= laravel_header.is_some();
        let vpn_date = parse_openvpn_header(text);
        openvpn |= !laravel && vpn_date.is_some();
        // Once a Laravel header is recognised, only another Laravel header starts
        // an entry. Exception chains, JSON context and closing quotes are bodies,
        // even when they are not indented or resemble another log format.
        let (timestamp, level, starts_entry) = if laravel {
            (
                laravel_header.map(|(date, _)| date),
                laravel_header.map(|(_, level)| level),
                laravel_header.is_some(),
            )
        } else if openvpn {
            (vpn_date, header(text).1, vpn_date.is_some())
        } else {
            w3c_header(log_prefix(text), &mut w3c_fields).unwrap_or_else(|| header(text))
        };
        if !laravel && !openvpn && log_prefix(text).starts_with("#Fields:") {
            w3c_headers.push((offset, log_prefix(text).to_string()));
        }
        if starts_entry || entries.is_empty() {
            entries.push(Entry {
                offset,
                length,
                line: current_line,
                lines: 1,
                timestamp,
                level,
                group_hash: OnceLock::new(),
            });
        } else if let Some(last) = entries.last_mut() {
            last.length += length;
            last.lines = current_line - last.line + 1;
        }
        offset += length;
        if newline {
            current_line += 1;
        }
    }
    if encoding == Encoding::Utf8
        && (validator.invalid || (!validator.tail.is_empty() && !appending))
    {
        // Rebuild consistently as Latin-1 only when UTF-8 validation fails.
        // Ordinary UTF-8 files still need just one streaming indexing pass.
        let mut rebuilt = build_index_encoded(
            path,
            previous,
            Some(Encoding::Latin1),
            LogSource {
                file,
                metadata,
                original: source_metadata,
                gzip,
                reused: false,
            },
        )?;
        Arc::get_mut(&mut rebuilt).unwrap().elapsed_ms = started.elapsed().as_millis();
        return Ok(rebuilt);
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
        openvpn,
        w3c_fields,
        w3c_headers,
        encoding,
        source_metadata,
        gzip,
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
    Ok(index
        .encoding
        .decode(&bytes)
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

fn json_timestamp_range(text: &str, key: &str) -> Option<std::ops::Range<usize>> {
    let bytes = text.as_bytes();
    let mut depth = 0usize;
    let mut at = 0;
    let mut found = None;
    while at < bytes.len() {
        match bytes[at] {
            b'{' | b'[' => depth += 1,
            b'}' | b']' => depth = depth.saturating_sub(1),
            b'"' => {
                let start = at;
                at += 1;
                while at < bytes.len() && bytes[at] != b'"' {
                    if bytes[at] == b'\\' {
                        at += 1;
                    }
                    at += 1;
                }
                if at >= bytes.len() {
                    break;
                }
                let mut next = at + 1;
                while next < bytes.len() && bytes[next].is_ascii_whitespace() {
                    next += 1;
                }
                if depth == 1
                    && bytes.get(next) == Some(&b':')
                    && serde_json::from_str::<String>(&text[start..=at])
                        .ok()
                        .as_deref()
                        == Some(key)
                {
                    next += 1;
                    while next < bytes.len() && bytes[next].is_ascii_whitespace() {
                        next += 1;
                    }
                    if bytes.get(next) == Some(&b'"') {
                        // Timestamp strings accepted by parse_date contain no
                        // escaped quotes. Preserve all surrounding JSON tokens.
                        let end = text[next + 1..].find('"').map(|offset| next + 1 + offset)?;
                        found = Some(next + 1..end);
                    }
                }
            }
            _ => {}
        }
        at += 1;
    }
    found
}

// Compare complete entries with only the recognised header timestamp removed.
// Keep bodies on disk: even very large entries use bounded comparison buffers.
fn grouping_reader<'a>(index: &'a Index, entry: &Entry) -> Result<(impl Read + 'a, u64), String> {
    let mut end = entry.offset + entry.length;
    let mut ending = [0; 2];
    let amount = entry.length.min(2) as usize;
    index
        .file
        .read_exact_at(&mut ending[..amount], end - amount as u64)
        .map_err(|error| error.to_string())?;
    for byte in ending[..amount].iter().rev() {
        if !matches!(byte, b'\r' | b'\n') {
            break;
        }
        end -= 1;
    }
    let mut prefix = vec![0; (end - entry.offset).min(PREVIEW_LIMIT as u64) as usize];
    index
        .file
        .read_exact_at(&mut prefix, entry.offset)
        .map_err(|error| error.to_string())?;
    if index.encoding == Encoding::Utf8
        && let Err(error) = std::str::from_utf8(&prefix)
        && error.error_len().is_none()
    {
        prefix.truncate(error.valid_up_to());
    }
    let tail = entry.offset + prefix.len() as u64;
    let first_end = prefix
        .iter()
        .position(|byte| *byte == b'\n')
        .unwrap_or(prefix.len());
    let first = index.encoding.decode(&prefix[..first_end]);
    let mut first = log_prefix(&first).to_string();
    if entry.timestamp.is_some() {
        if first.starts_with('{')
            && let Ok(value) = serde_json::from_str::<Value>(&first)
        {
            if let Some(object) = value.as_object() {
                // Match the timestamp field chosen by header(); other date
                // fields may be event data and must remain part of identity.
                if let Some(key) = ["timestamp", "datetime", "time", "@timestamp", "date"]
                    .into_iter()
                    .find(|key| {
                        object
                            .get(*key)
                            .and_then(Value::as_str)
                            .and_then(parse_date)
                            .is_some()
                    })
                {
                    if let Some(range) = json_timestamp_range(&first, key) {
                        first.replace_range(range, "");
                    }
                }
            }
        } else if let Some(capture) = date_pattern().captures(&first) {
            let date = capture.get(1).unwrap();
            first.replace_range(date.range(), "");
        } else if let Some(capture) = openvpn_pattern().captures(&first) {
            let date = capture.name("date").unwrap();
            first.replace_range(date.range(), "");
        } else if let Some(start) = first.find('[')
            && let Some(length) = first[start + 1..].find(']')
            && parse_date(&first[start + 1..start + 1 + length]).is_some()
        {
            first.replace_range(start + 1..start + 1 + length, "");
        } else if first.len() >= 15
            && first.is_char_boundary(15)
            && NaiveDateTime::parse_from_str(
                &format!("{} {}", Local::now().year(), &first[..15]),
                "%Y %b %e %H:%M:%S",
            )
            .is_ok()
        {
            first.replace_range(..15, "");
        }
    }
    let mut canonical = first.into_bytes();
    canonical.extend_from_slice(&prefix[first_end..]);
    let length = canonical.len() as u64 + end - tail;
    Ok((
        Cursor::new(canonical).chain(PositionalReader {
            file: &index.file,
            position: tail,
            end,
        }),
        length,
    ))
}

fn grouping_hash(index: &Index, entry: &Entry) -> Result<u64, String> {
    if let Some(hash) = entry.group_hash.get() {
        return Ok(*hash);
    }
    let (mut reader, mut remaining) = grouping_reader(index, entry)?;
    let mut hash = DefaultHasher::new();
    let mut buffer = [0; 8192];
    // Fixed chunks ensure hashing is independent of timestamp/header length.
    while remaining > 0 {
        let amount = remaining.min(buffer.len() as u64) as usize;
        reader
            .read_exact(&mut buffer[..amount])
            .map_err(|error| error.to_string())?;
        hash.write(&buffer[..amount]);
        remaining -= amount as u64;
    }
    let hash = hash.finish();
    let _ = entry.group_hash.set(hash);
    Ok(hash)
}

fn identical_entries(index: &Index, left: usize, right: usize) -> Result<bool, String> {
    let left = &index.entries[left];
    let right = &index.entries[right];
    if left.timestamp.is_none() || left.timestamp != right.timestamp || left.level != right.level {
        return Ok(false);
    }
    let (mut left, length) = grouping_reader(index, left)?;
    let (mut right, other_length) = grouping_reader(index, right)?;
    if length != other_length {
        return Ok(false);
    }
    let mut remaining = length;
    let mut a = [0; 8192];
    let mut b = [0; 8192];
    while remaining > 0 {
        let amount = remaining.min(a.len() as u64) as usize;
        left.read_exact(&mut a[..amount])
            .map_err(|error| error.to_string())?;
        right
            .read_exact(&mut b[..amount])
            .map_err(|error| error.to_string())?;
        if a[..amount] != b[..amount] {
            return Ok(false);
        }
        remaining -= amount as u64;
    }
    Ok(true)
}

impl Results {
    fn arrange_groups(&mut self, all_expanded: bool, toggled: &[usize]) {
        let toggled: HashSet<usize> = toggled.iter().copied().collect();
        self.open_groups = self
            .ids
            .iter()
            .enumerate()
            .filter_map(|(position, id)| {
                (self.group_counts[position] > 1 && (all_expanded != toggled.contains(id)))
                    .then_some(*id)
            })
            .collect();
        let mut children: HashMap<usize, Vec<usize>> = HashMap::new();
        for (position, head) in self.group_heads.iter().enumerate() {
            if position != *head && self.open_groups.contains(&self.ids[*head]) {
                children.entry(*head).or_default().push(position);
            }
        }
        self.visible.clear();
        for (position, head) in self.group_heads.iter().enumerate() {
            if position == *head {
                self.visible.push(position);
                if let Some(children) = children.get(head) {
                    self.visible.extend(children);
                }
            }
        }
        self.positions = vec![0; self.ids.len()];
        for (row, position) in self.visible.iter().enumerate() {
            self.positions[*position] = row;
        }
        for (position, head) in self.group_heads.iter().enumerate() {
            if !self.open_groups.contains(&self.ids[*head]) {
                self.positions[position] = self.positions[*head];
            }
        }
        self.matches = if self.search.is_some() {
            (0..self.visible.len()).collect()
        } else {
            self.highlight_locations
                .iter()
                .map(|(position, _)| self.positions[*position])
                .collect()
        };
        self.matches.sort_unstable();
        self.matches.dedup();
        // Positions follow displayed entries, including matches in collapsed bodies.
        // Short logs have one bucket per row; large logs keep a bounded overview.
        self.minimap = vec![MinimapBin::default(); self.visible.len().min(MINIMAP_BINS)];
        for (position, hits) in &self.highlight_locations {
            let bin = minimap_bin(
                self.positions[*position],
                self.visible.len(),
                self.minimap.len(),
            );
            for hit in hits {
                self.minimap[bin].highlights |= 1 << (self.rule_colours[hit.rule] % 6);
            }
        }
        if self.search.is_some() {
            for bin in &mut self.minimap {
                bin.search = true;
            }
        }
    }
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
            // Literal and regular-expression matches apply to individual lines.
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
                let text = index.encoding.decode(&line);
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
                search_hit |=
                    !search_hit && search.as_ref().is_some_and(|regex| regex.is_match(&text));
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
        if any {
            highlight_locations.push((ids.len(), hits));
        }
        ids.push(id);
    }
    let mut group_heads: Vec<usize> = (0..ids.len()).collect();
    let mut group_counts = vec![1; ids.len()];
    let mut group_ordinals = vec![1; ids.len()];
    if query.merge_same_time {
        let mut heads: HashMap<i64, usize> = HashMap::new();
        for (position, id) in ids.iter().enumerate() {
            let Some(timestamp) = index.entries[*id].timestamp else {
                continue;
            };
            let head = *heads.entry(timestamp.div_euclid(1000)).or_insert(position);
            if position != head {
                group_heads[position] = head;
                group_counts[head] += 1;
                group_ordinals[position] = group_counts[head];
            }
        }
    } else if query.group_duplicates {
        let mut candidates: HashMap<(i64, u64), Vec<usize>> = HashMap::new();
        for (position, id) in ids.iter().enumerate() {
            let Some(timestamp) = index.entries[*id].timestamp else {
                continue;
            };
            let hash = grouping_hash(&index, &index.entries[*id])?;
            let bucket = candidates.entry((timestamp, hash)).or_default();
            let mut head = None;
            for candidate in bucket.iter() {
                // Hashes narrow the search; full comparison prevents collisions
                // from ever hiding different messages, contexts or stack traces.
                if identical_entries(&index, ids[*candidate], *id)? {
                    head = Some(*candidate);
                    break;
                }
            }
            if let Some(head) = head {
                group_heads[position] = head;
                group_counts[head] += 1;
                group_ordinals[position] = group_counts[head];
            } else {
                bucket.push(position);
            }
        }
    }
    let mut group_matching_rules: HashMap<usize, Vec<usize>> = HashMap::new();
    if query.merge_same_time {
        for (position, hits) in &highlight_locations {
            let rules = group_matching_rules
                .entry(group_heads[*position])
                .or_default();
            for hit in hits {
                if !rules.contains(&hit.rule) {
                    rules.push(hit.rule);
                }
            }
            rules.sort_unstable();
        }
    }
    let mut results = Results {
        index,
        ids,
        visible: Vec::new(),
        positions: Vec::new(),
        group_heads,
        group_counts,
        group_ordinals,
        open_groups: HashSet::new(),
        merge_same_time: query.merge_same_time,
        matches: Vec::new(),
        group_matching_rules,
        highlight_locations,
        rules,
        rule_counts,
        elapsed_ms: 0,
        minimap: Vec::new(),
        search,
        rule_colours: query.rules.iter().map(|rule| rule.colour).collect(),
    };
    results.arrange_groups(
        !query.merge_same_time && query.groups_expanded,
        if query.merge_same_time {
            &[]
        } else {
            &query.expanded_groups
        },
    );
    results.elapsed_ms = started.elapsed().as_millis();
    Ok(results)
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
    json!({"path": index.path, "bytes": index.metadata.len(), "source_bytes": index.source_metadata.len(),
        "gzip": index.gzip, "total": index.entries.len(),
        "lines": index.line_count, "visible": results.visible.len(), "filtered": results.ids.len(), "matches": results.matches,
        "latest_position":results.positions.last(),
        "groups": results.group_counts.iter().filter(|count| **count > 1).count(), "collapsed_groups": results.group_counts.iter().enumerate().filter(|(position, count)| **count > 1 && !results.open_groups.contains(&results.ids[*position])).count(),
        "rule_counts": results.rule_counts, "levels": levels, "from": minimum, "to": maximum,
        "bins": bins, "minimap": results.minimap, "encoding": index.encoding.name(),
        "index_ms": index.elapsed_ms, "query_ms": results.elapsed_ms,
        "reset_bookmarks": index.reset_bookmarks, "format": if index.laravel { "Laravel" } else { "Auto" }})
}

#[derive(Serialize)]
struct Highlight {
    start: usize,
    length: usize,
    rule: usize,
}

#[derive(Serialize)]
struct SearchMatch {
    start: usize,
    length: usize,
}

fn search_matches(pattern: Option<&Regex>, text: &str, limit: usize) -> Vec<SearchMatch> {
    let Some(pattern) = pattern else {
        return Vec::new();
    };
    let mut matches = Vec::new();
    let mut previous_end = 0;
    let mut utf16_offset = 0;
    for found in pattern.find_iter(text).take(limit) {
        let start = utf16_offset + text[previous_end..found.start()].encode_utf16().count();
        let length = text[found.start()..found.end()].encode_utf16().count();
        if length > 0 {
            matches.push(SearchMatch { start, length });
        }
        previous_end = found.end();
        utf16_offset = start + length;
    }
    matches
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
            text = results.index.encoding.decode(&bytes).into_owned();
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
        previews.push(
            json!({"rule":location.rule,"line":location.line,"start":begin,
            "text":format!("{prefix}{excerpt}{suffix}"),"highlights":spans}),
        );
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

fn stack_frames(text: &str) -> Vec<StackFrame> {
    static FRAME: OnceLock<Regex> = OnceLock::new();
    static FRAME_START: OnceLock<Regex> = OnceLock::new();
    let frame_pattern = FRAME.get_or_init(|| {
        Regex::new(r"^#(?<number>\d+) (?<file>.+?)\((?<line>\d+)\): (?<call>.*)$")
            .expect("valid stack frame")
    });
    let start_pattern = FRAME_START
        .get_or_init(|| Regex::new(r"^#(?<number>\d+) (?<call>.*)$").expect("valid frame prefix"));
    text.lines()
        .filter_map(|line| {
            let line = line.trim_start();
            let start = start_pattern.captures(line)?;
            if let Some(capture) = frame_pattern.captures(line) {
                let file = capture["file"].to_string();
                Some(StackFrame {
                    number: capture["number"].parse().unwrap_or(0),
                    application: !file.contains("/vendor/") && !file.contains("/Herd.app/"),
                    file,
                    line: capture["line"].parse().ok(),
                    call: capture["call"].to_string(),
                })
            } else {
                Some(StackFrame {
                    number: start["number"].parse().unwrap_or(0),
                    file: String::new(),
                    line: None,
                    call: start["call"].to_string(),
                    application: false,
                })
            }
        })
        .collect()
}

fn exception_location(message: &str, separator: &str) -> (String, Option<String>) {
    if let Some((message, location)) = message.rsplit_once(separator)
        && location
            .rsplit_once(':')
            .is_some_and(|(_, line)| line.parse::<u64>().is_ok())
    {
        return (message.to_string(), Some(location.to_string()));
    }
    (message.to_string(), None)
}

fn php_trace_marker() -> &'static Regex {
    static MARKER: OnceLock<Regex> = OnceLock::new();
    MARKER
        .get_or_init(|| Regex::new(r"(?m)^[\t ]*Stack trace:\r?$").expect("valid PHP trace marker"))
}

fn php_exception_sections(text: &str) -> Vec<ExceptionInfo> {
    static NEXT: OnceLock<Regex> = OnceLock::new();
    static CLASS: OnceLock<Regex> = OnceLock::new();
    let next = NEXT
        .get_or_init(|| Regex::new(r"(?m)^Next [\w\\]+: ").expect("valid PHP exception boundary"));
    let class = CLASS.get_or_init(|| Regex::new(r"^[\w\\]+$").expect("valid PHP exception class"));
    let boundaries: Vec<usize> = std::iter::once(0)
        .chain(next.find_iter(text).map(|found| found.start()))
        .chain(std::iter::once(text.len()))
        .collect();
    let mut exceptions: Vec<ExceptionInfo> = boundaries
        .windows(2)
        .filter_map(|range| {
            let section = text[range[0]..range[1]].trim();
            let marker = php_trace_marker().find(section)?;
            let headline = section[..marker.start()].trim_end();
            let headline = headline
                .strip_prefix("Uncaught ")
                .or_else(|| headline.strip_prefix("Next "))
                .unwrap_or(headline);
            let (class_name, message) = headline.split_once(": ")?;
            if !class.is_match(class_name) {
                return None;
            }
            let (message, location) = exception_location(message, " in ");
            location.as_ref()?;
            Some(ExceptionInfo {
                class_name: class_name.to_string(),
                message,
                location,
                frames: stack_frames(&section[marker.end()..]),
            })
        })
        .collect();
    // PHP prints the earliest cause first and each enclosing exception after Next.
    exceptions.reverse();
    exceptions
}

fn exception_sections(text: &str) -> Vec<ExceptionInfo> {
    static TRACE: OnceLock<Regex> = OnceLock::new();
    let trace = TRACE.get_or_init(|| {
        Regex::new(r"(?m)^[\t ]*\[stacktrace\]\r?$").expect("valid Monolog trace marker")
    });
    let mut exceptions = Vec::new();
    for section in text.split("[previous exception]").map(str::trim) {
        if let Some(section) = section.strip_prefix("[object] (")
            && let Some((class_name, rest)) = section.split_once("(code:")
        {
            let (header, frames) = trace.find(rest).map_or((rest, ""), |marker| {
                (&rest[..marker.start()], &rest[marker.end()..])
            });
            let header = header.trim_end();
            let header = header.strip_suffix(')').unwrap_or(header);
            let message = header.split_once("): ").map_or(header, |(_, text)| text);
            let (mut message, location) = exception_location(message, " at ");
            let embedded = php_exception_sections(&message);
            if !embedded.is_empty()
                && let Some(marker) = php_trace_marker().find(&message)
            {
                message = message[..marker.start()].trim_end().to_string();
            }
            exceptions.push(ExceptionInfo {
                class_name: class_name.trim().to_string(),
                message,
                location,
                frames: stack_frames(frames),
            });
            exceptions.extend(embedded);
        } else {
            let native = php_exception_sections(section);
            if native.is_empty() {
                exceptions.push(ExceptionInfo {
                    class_name: "Exception".to_string(),
                    message: section.lines().next().unwrap_or(section).to_string(),
                    location: None,
                    frames: stack_frames(section),
                });
            } else {
                exceptions.extend(native);
            }
        }
    }
    exceptions
}

fn row(results: &Results, at: usize, detail: bool) -> Result<Value, String> {
    row_with_limit(results, at, detail, PREVIEW_LIMIT)
}

fn row_with_limit(
    results: &Results,
    at: usize,
    detail: bool,
    preview_limit: usize,
) -> Result<Value, String> {
    let at = *results.visible.get(at).ok_or("Entry no longer available")?;
    let id = *results.ids.get(at).ok_or("Entry no longer available")?;
    let head = results.group_heads[at];
    let entry = &results.index.entries[id];
    let limit = if detail { DETAIL_LIMIT } else { preview_limit };
    let raw = read_entry(&results.index, entry, limit)?;
    let first = raw.lines().next().unwrap_or("");
    // Retain the field declaration when exporting selected/filtered W3C rows.
    // Store declarations once per file, rather than adding metadata to every entry.
    let export_header = if detail && !log_prefix(first).starts_with('#') {
        let headers = &results.index.w3c_headers;
        headers
            .partition_point(|(offset, _)| *offset < entry.offset)
            .checked_sub(1)
            .map(|at| headers[at].1.as_str())
    } else {
        None
    };
    let mut message = first.to_string();
    let mut channel = None;
    let mut original_level = None;
    let mut context = None;
    let mut exceptions = Vec::new();
    let mut message_body = None;
    if let Some(found) = date_pattern().find(first) {
        message = first[found.end()..]
            .trim_start_matches([']', ' ', '\t'])
            .to_string();
    }
    let clean_first = log_prefix(first);
    if let Some(capture) = openvpn_pattern().captures(clean_first) {
        message = clean_first[capture.get(0).unwrap().end()..].to_string();
    } else if clean_first.starts_with('[')
        && let Some(end) = clean_first.find(']')
        && parse_date(&clean_first[1..end]).is_some()
    {
        message = clean_first[end + 1..].trim_start().to_string();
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
        }
        if detail {
            let body = &raw[value.start()..];
            let mut message_end = body.len();
            for start in pattern.find_iter(body).take(32) {
                if let Some(decoded) = decode_monolog_context(&body[start.start() + 1..]) {
                    context = Some(decoded);
                    message_end = start.start();
                    break;
                }
            }
            message_body = Some(body[..message_end].trim_end().to_string());
            if let Some(Value::Object(values)) = context.as_mut()
                && let Some(exception) = values.remove("exception")
            {
                if let Some(text) = exception.as_str() {
                    exceptions = exception_sections(text);
                } else {
                    values.insert("exception".to_string(), exception);
                }
            }
            if exceptions.is_empty()
                && let Some(Value::Object(values)) = context.as_mut()
                && let Some(trace) = values.get("trace").and_then(Value::as_str)
            {
                let frames = stack_frames(trace);
                if !frames.is_empty() {
                    let location = values.get("file").and_then(Value::as_str).map(|file| {
                        values
                            .get("line")
                            .and_then(Value::as_u64)
                            .map_or_else(|| file.to_string(), |line| format!("{file}:{line}"))
                    });
                    exceptions.push(ExceptionInfo {
                        class_name: "Stack trace".to_string(),
                        message: message_body.as_deref().unwrap_or(&message).to_string(),
                        location,
                        frames,
                    });
                    values.remove("trace");
                }
            }
            if exceptions.is_empty() {
                exceptions = php_exception_sections(&body[..message_end]);
            }
        }
    }
    let target = if detail { &raw } else { &message };
    let context_json = context
        .as_ref()
        .map(|value| serde_json::to_string_pretty(value).unwrap_or_default());
    let highlights = text_highlights(results, target);
    let search_matches = search_matches(results.search.as_ref(), &message, 1000);
    let matching_rules: Vec<usize> = results
        .group_matching_rules
        .get(&head)
        .cloned()
        .unwrap_or_else(|| {
            entry_highlights(results, at)
                .iter()
                .map(|hit| hit.rule)
                .collect()
        });
    let match_previews = if detail {
        highlight_previews(results, at, entry)?
    } else {
        Vec::new()
    };
    Ok(
        json!({"id":id,"line":entry.line,"lines":entry.lines,"timestamp":entry.timestamp,
        "group_id":results.ids[head],"group_count":results.group_counts[head],"group_expanded":results.open_groups.contains(&results.ids[head]),"group_ordinal":results.group_ordinals[at],"time_group":results.merge_same_time && results.group_counts[head] > 1,
        "level":original_level.unwrap_or_else(|| entry.level.map(|level| LEVELS[level]).unwrap_or("TEXT").to_string()), "message":message,
        "channel":channel,"context":context,"context_json":context_json,"exceptions":exceptions,"message_body":message_body,
        "raw":if detail { raw.as_str() } else { "" }, "export_header":export_header, "preview":raw.lines().skip(1).take(8).collect::<Vec<_>>().join("\n"),
        "bytes":entry.length,"truncated":entry.length > limit as u64,"highlights":highlights,"search_matches":search_matches,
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
/// `handle` must be live results and `text` a valid NUL-terminated UTF-8 string.
/// Reuse the original search and physical-line semantics in a detail reader.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_search_text(
    handle: *const c_void,
    text: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!([]));
    }
    let results = unsafe { &*handle.cast::<Results>() };
    let Ok(text) = (unsafe { input(text) }) else {
        return owned_json(json!([]));
    };
    let mut matches = Vec::new();
    let mut offset = 0;
    for line in text.split_inclusive('\n') {
        if matches.len() >= 1000 {
            break;
        }
        for mut found in search_matches(results.search.as_ref(), line, 1000 - matches.len()) {
            found.start += offset;
            matches.push(found);
        }
        offset += line.encode_utf16().count();
    }
    owned_json(json!(matches))
}

/// # Safety
/// `handle` must be live results, `config` a NUL-terminated query and non-null
/// `error` writable. Regroup immutable search results without reading the file.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_regroup(
    handle: *const c_void,
    config: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_void {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let started = Instant::now();
    let result = unsafe { input(config) }
        .and_then(|text| serde_json::from_str::<Query>(text).map_err(|error| error.to_string()));
    match result {
        Ok(query) => {
            let mut results = unsafe { &*handle.cast::<Results>() }.clone();
            if results.merge_same_time != query.merge_same_time {
                unsafe {
                    fail(error, "Changing the merge mode requires a new query".into());
                }
                return std::ptr::null_mut();
            }
            results.arrange_groups(
                !query.merge_same_time && query.groups_expanded,
                if query.merge_same_time {
                    &[]
                } else {
                    &query.expanded_groups
                },
            );
            results.elapsed_ms = started.elapsed().as_millis();
            Box::into_raw(Box::new(results)).cast()
        }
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
pub unsafe extern "C" fn lumen_entry_id(handle: *const c_void, row: usize) -> usize {
    if handle.is_null() {
        return usize::MAX;
    }
    let results = unsafe { &*handle.cast::<Results>() };
    results
        .visible
        .get(row)
        .map_or(usize::MAX, |position| results.ids[*position])
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_entry_position(handle: *const c_void, id: usize) -> usize {
    if handle.is_null() {
        return usize::MAX;
    }
    let results = unsafe { &*handle.cast::<Results>() };
    let Ok(position) = results.ids.binary_search(&id) else {
        return usize::MAX;
    };
    results.positions[position]
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
/// Read a bounded page of merged entries, retaining file order and original text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_time_group_page(
    handle: *const c_void,
    id: usize,
    start: usize,
) -> *mut c_char {
    let read = || -> Result<Value, String> {
        if handle.is_null() {
            return Err("Missing results".into());
        }
        let results = unsafe { &*handle.cast::<Results>() };
        let position = results
            .ids
            .binary_search(&id)
            .map_err(|_| "Entry no longer available")?;
        let head = results.group_heads[position];
        if !results.merge_same_time || results.group_counts[head] <= 1 {
            return Err("This row is not a merged time group".into());
        }
        let total = results.group_counts[head];
        let first_timestamp = results.index.entries[results.ids[head]]
            .timestamp
            .ok_or("Missing group timestamp")?;
        if start >= total {
            return Err("Entry no longer available".into());
        }
        let mut text = String::new();
        let mut end = start;
        let mut truncated = false;
        for (position, _) in results
            .group_heads
            .iter()
            .enumerate()
            .filter(|(_, group)| **group == head)
            .skip(start)
        {
            let entry = &results.index.entries[results.ids[position]];
            if end > start
                && (end - start >= 256 || text.len() as u64 + entry.length > DETAIL_LIMIT as u64)
            {
                break;
            }
            let raw = read_entry(&results.index, entry, DETAIL_LIMIT)?;
            let level = entry.level.map(|level| LEVELS[level]).unwrap_or("TEXT");
            let timestamp = entry.timestamp.ok_or("Missing entry timestamp")?;
            let time = Local
                .timestamp_millis_opt(timestamp)
                .single()
                .ok_or("Invalid entry timestamp")?;
            if !text.is_empty() {
                text.push_str("\n\n");
            }
            text.push_str(&format!(
                "━━━━━━━━  Entry {} of {} · {} · {:+} ms from first · {} · Line {}  ━━━━━━━━\n\n",
                end + 1,
                total,
                time.format("%H:%M:%S%.3f"),
                timestamp - first_timestamp,
                level,
                entry.line
            ));
            text.push_str(raw.trim_end_matches(['\r', '\n']));
            if entry.length > DETAIL_LIMIT as u64 {
                text.push_str("\n\n[This entry exceeds 16 MiB; the remaining text is available in the source log.]");
                truncated = true;
            }
            end += 1;
        }
        Ok(
            json!({"text":text,"start":start,"end":end,"total":total,"next":(end < total).then_some(end),"truncated":truncated}),
        )
    };
    match read() {
        Ok(value) => owned_json(value),
        Err(error) => owned_json(json!({"error":error})),
    }
}

/// # Safety
/// `handle` must be live and `selection` a valid NUL-terminated JSON array or null.
/// A selected collapsed row represents every occurrence in its group.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_export_ids(
    handle: *const c_void,
    selection: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!([]));
    }
    let results = unsafe { &*handle.cast::<Results>() };
    if selection.is_null() {
        return owned_json(json!(results.ids));
    }
    let selected: Vec<usize> =
        serde_json::from_slice(unsafe { CStr::from_ptr(selection) }.to_bytes()).unwrap_or_default();
    let selected: HashSet<usize> = selected
        .into_iter()
        .filter_map(|row| results.visible.get(row).copied())
        .collect();
    let ids: Vec<usize> = results
        .ids
        .iter()
        .enumerate()
        .filter_map(|(position, id)| {
            let head = results.group_heads[position];
            (selected.contains(&position)
                || (selected.contains(&head) && !results.open_groups.contains(&results.ids[head])))
            .then_some(*id)
        })
        .collect();
    owned_json(json!(ids))
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_export_entry(handle: *const c_void, id: usize) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!({"error":"Missing results"}));
    }
    let results = unsafe { &*handle.cast::<Results>() };
    if results.ids.binary_search(&id).is_err() {
        return owned_json(json!({"error":"Entry no longer available"}));
    }
    let entry = &results.index.entries[id];
    match read_entry(&results.index, entry, DETAIL_LIMIT) {
        Ok(raw) => {
            let headers = &results.index.w3c_headers;
            let header = if !log_prefix(raw.lines().next().unwrap_or("")).starts_with('#') {
                headers
                    .partition_point(|(offset, _)| *offset < entry.offset)
                    .checked_sub(1)
                    .map(|at| headers[at].1.as_str())
            } else {
                None
            };
            owned_json(
                json!({"raw":raw,"export_header":header,"truncated":entry.length > DETAIL_LIMIT as u64}),
            )
        }
        Err(error) => owned_json(json!({"error":error})),
    }
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
/// Reads at most 1 KiB per sampled entry, independent of the source file size.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_minimap_samples(handle: *const c_void, count: usize) -> *mut c_char {
    if handle.is_null() {
        return owned_json(json!([]));
    }
    let results = unsafe { &*handle.cast::<Results>() };
    let count = count.min(1024).min(results.visible.len());
    let mut samples = Vec::with_capacity(count);
    for slot in 0..count {
        let position = if count <= 1 {
            0
        } else {
            (slot as u128 * (results.visible.len() - 1) as u128 / (count - 1) as u128) as usize
        };
        if let Ok(value) = row_with_limit(results, position, false, 1024) {
            let text = value["message"].as_str().unwrap_or("");
            let search = search_matches(results.search.as_ref(), text, 128);
            samples.push(
                json!({"row": position, "text": text, "level": value["level"],
                "preview": value["preview"], "highlights": value["highlights"], "search": search}),
            );
        }
    }
    owned_json(json!(samples))
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_minimap_fraction(handle: *const c_void, row: usize) -> f64 {
    if handle.is_null() {
        return 0.0;
    }
    let results = unsafe { &*handle.cast::<Results>() };
    if !results.open_groups.is_empty() {
        return row.min(results.visible.len()) as f64 / results.visible.len().max(1) as f64;
    }
    results.visible.get(row).map_or(1.0, |position| {
        (results.index.entries[results.ids[*position]].line - 1) as f64
            / results.index.line_count.max(1) as f64
    })
}

/// # Safety
/// `handle` must remain a live results handle until this call returns.
/// Returns SIZE_MAX when no entries are visible.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumen_minimap_row(handle: *const c_void, fraction: f64) -> usize {
    if handle.is_null() {
        return usize::MAX;
    }
    let results = unsafe { &*handle.cast::<Results>() };
    if results.visible.is_empty() {
        return usize::MAX;
    }
    if !results.open_groups.is_empty() {
        return ((fraction.clamp(0.0, 1.0) * results.visible.len() as f64).round() as usize)
            .min(results.visible.len() - 1);
    }
    let line = fraction.clamp(0.0, 1.0) * results.index.line_count.max(1) as f64;
    let after = results.visible.partition_point(|position| {
        (results.index.entries[results.ids[*position]].line - 1) as f64 <= line
    });
    let before = after.saturating_sub(1);
    // A line inside a multiline entry belongs to that entry, even when its
    // headline is farther away than the following filtered result.
    let entry = &results.index.entries[results.ids[results.visible[before]]];
    if line < (entry.line + entry.lines - 1) as f64 || after == results.visible.len() {
        return before;
    }
    let next = &results.index.entries[results.ids[results.visible[after]]];
    if line - (entry.line - 1) as f64 <= (next.line - 1) as f64 - line {
        before
    } else {
        after
    }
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
