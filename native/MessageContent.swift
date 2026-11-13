import Foundation

struct MessagePayload: Identifiable {
    enum Kind: String { case json = "JSON", xml = "XML" }
    let range: NSRange
    let kind: Kind
    let formatted: String
    var id: Int { range.location }
    var preview: String {
        String(formatted.prefix(1800).split(separator: "\n", omittingEmptySubsequences: false).prefix(14).joined(separator: "\n"))
    }
}

final class MessageContent: NSObject {
    let source: String
    let formatted: String
    let payloads: [MessagePayload]
    let decodedMessage: String?
    var languages: String { Array(Set(payloads.map { $0.kind.rawValue })).sorted().joined(separator: " · ") }

    // Interpret standalone HTML line breaks in prose, keeping JSON strings and
    // complete XML documents byte-for-byte intact outside pretty formatting.
    var readableText: String {
        let original = source as NSString
        var output = ""
        var consumed = 0
        for payload in payloads {
            output += Self.readableProse(original.substring(with: NSRange(location: consumed, length: payload.range.location - consumed)))
            output += original.substring(with: payload.range)
            consumed = NSMaxRange(payload.range)
        }
        return output + Self.readableProse(original.substring(from: consumed))
    }

    private static let lineBreak = try! NSRegularExpression(pattern: #"(?i)<br\s*/?>"#)

    private static func readableProse(_ text: String) -> String {
        guard text.contains("<") else { return text }
        return lineBreak.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "\n")
    }

    private static func lineBreakEnd(_ units: [UInt16], from start: Int) -> Int? {
        guard start + 3 < units.count,
              units[start + 1] == 98 || units[start + 1] == 66,
              units[start + 2] == 114 || units[start + 2] == 82 else { return nil }
        var end = start + 3
        while end < units.count, isSpace(units[end]) { end += 1 }
        if end < units.count, units[end] == 47 { end += 1 }
        return end < units.count && units[end] == 62 ? end + 1 : nil
    }

    private static let blockLimit = 16_777_216
    private static let outputLimit = 67_108_864
    private static let cache: NSCache<NSString, MessageContent> = {
        let cache = NSCache<NSString, MessageContent>()
        cache.countLimit = 24
        cache.totalCostLimit = 134_217_728
        return cache
    }()

    static func read(_ text: String) -> MessageContent {
        let key = text as NSString
        if let saved = cache.object(forKey: key) { return saved }
        let content = MessageContent(text)
        cache.setObject(content, forKey: key, cost: text.utf8.count + content.formatted.utf8.count)
        return content
    }

    static func cached(_ text: String) -> MessageContent? {
        cache.object(forKey: text as NSString)
    }

    private init(_ text: String) {
        source = text
        let units = Array(text.utf16)
        let original = text as NSString
        let nonWhitespace = CharacterSet.whitespacesAndNewlines.inverted
        let firstContent = original.rangeOfCharacter(from: nonWhitespace).location
        let lastContent = original.rangeOfCharacter(from: nonWhitespace, options: .backwards)
        var payloads: [MessagePayload] = []
        var decodedMessage: String?
        var position = 0
        var budget = max(4096, units.count * 4)
        var outputSize = units.count
        var attempts = 0
        while position < units.count, budget > 0, payloads.count < 64, attempts < 128 {
            budget -= 1
            let start = position
            let end: Int?
            let kind: MessagePayload.Kind
            if units[position] == 123 || units[position] == 91 {
                kind = .json
                end = Self.jsonEnd(units, from: position, budget: &budget)
            } else if units[position] == 60 {
                if let end = Self.lineBreakEnd(units, from: position),
                   !(units[..<position].allSatisfy(Self.isSpace) && units[end...].allSatisfy(Self.isSpace)) {
                    position = end
                    continue
                }
                kind = .xml
                end = Self.xmlEnd(units, from: position, budget: &budget)
            } else { position += 1; continue }
            guard let end else { position += 1; continue }
            position = end
            attempts += 1
            let range = NSRange(location: start, length: end - start)
            let block = original.substring(with: range)
            let formatted: String?
            switch kind {
            case .json:
                guard let data = block.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) else { continue }
                // Add whitespace to the original tokens: reserialising can round
                // numbers, reorder fields or discard duplicate object keys.
                formatted = Self.formatJSON(Array(block.utf16))
                if formatted != nil, start == firstContent, end == NSMaxRange(lastContent),
                   let values = object as? [String: Any] {
                    decodedMessage = values["message"] as? String ?? values["msg"] as? String
                }
            case .xml: formatted = Self.formatXML(block)
            }
            guard let formatted else { continue }
            outputSize += formatted.utf16.count - range.length
            guard outputSize <= Self.outputLimit else { break }
            payloads.append(MessagePayload(range: range, kind: kind, formatted: formatted))
        }
        self.payloads = payloads
        self.decodedMessage = decodedMessage
        var output = ""
        var consumed = 0
        for payload in payloads {
            output += Self.readableProse(original.substring(with: NSRange(location: consumed, length: payload.range.location - consumed)))
            output += payload.formatted
            consumed = NSMaxRange(payload.range)
        }
        output += Self.readableProse(original.substring(from: consumed))
        formatted = output
    }

    private static func jsonEnd(_ units: [UInt16], from start: Int, budget: inout Int) -> Int? {
        var stack: [UInt16] = []
        var quoted = false
        var escaped = false
        let end = min(units.count, start + blockLimit)
        for position in start..<end {
            guard budget > 0 else { return nil }
            budget -= 1
            let unit = units[position]
            if quoted {
                if escaped { escaped = false }
                else if unit == 92 { escaped = true }
                else if unit == 34 { quoted = false }
                continue
            }
            if unit == 34 { quoted = true }
            else if unit == 123 || unit == 91 {
                guard stack.count < 128 else { return nil }
                stack.append(unit == 123 ? 125 : 93)
            } else if unit == 125 || unit == 93 {
                guard stack.last == unit else { return position + 1 }
                stack.removeLast()
                if stack.isEmpty { return position + 1 }
            }
        }
        return nil
    }

    private static func formatJSON(_ units: [UInt16]) -> String? {
        var output: [UInt16] = []
        output.reserveCapacity(min(outputLimit, units.count + units.count / 2))
        var depth = 0
        var quoted = false
        var escaped = false
        var previous: UInt16 = 0
        func newLine() {
            output.append(10)
            output.append(contentsOf: repeatElement(UInt16(32), count: depth * 2))
        }
        for (position, unit) in units.enumerated() {
            guard output.count < outputLimit else { return nil }
            if quoted {
                output.append(unit)
                if escaped { escaped = false }
                else if unit == 92 { escaped = true }
                else if unit == 34 { quoted = false }
                continue
            }
            if isSpace(unit) { continue }
            switch unit {
            case 34: quoted = true; output.append(unit)
            case 123, 91:
                output.append(unit); depth += 1
                let next = units[(position + 1)...].first { !isSpace($0) }
                if next != 125 && next != 93 { newLine() }
            case 125, 93:
                guard previous != 44 else { return nil }
                depth -= 1
                if previous != 123 && previous != 91 { newLine() }
                output.append(unit)
            case 44: output.append(unit); newLine()
            case 58: output.append(contentsOf: [58, 32])
            default: output.append(unit)
            }
            previous = unit
        }
        return String(decoding: output, as: UTF16.self)
    }

    private static func xmlEnd(_ units: [UInt16], from start: Int, budget: inout Int) -> Int? {
        var position = start
        var stack: [String] = []
        let limit = min(units.count, start + blockLimit)
        func matches(_ value: String, at position: Int) -> Bool {
            let token = Array(value.utf16)
            return position + token.count <= limit && units[position..<(position + token.count)].elementsEqual(token)
        }
        func skip(_ terminator: String, from position: inout Int) -> Bool {
            let length = terminator.utf16.count
            while position < limit, budget > 0 {
                budget -= 1
                if matches(terminator, at: position) { position += length; return true }
                position += 1
            }
            return false
        }
        while position < limit, budget > 0 {
            budget -= 1
            guard units[position] == 60 else {
                guard !stack.isEmpty || isSpace(units[position]) else { return nil }
                position += 1; continue
            }
            if matches("<!--", at: position) {
                position += 4
                guard skip("-->", from: &position) else { return nil }
                continue
            }
            if matches("<![CDATA[", at: position), !stack.isEmpty {
                position += 9
                guard skip("]]>", from: &position) else { return nil }
                continue
            }
            if matches("<?", at: position) {
                position += 2
                guard skip("?>", from: &position) else { return nil }
                continue
            }
            position += 1
            guard position < limit else { return nil }
            let closing = units[position] == 47
            if closing { position += 1 }
            guard position < limit, isNameStart(units[position]) else { return nil }
            let nameStart = position
            while position < limit, isNameCharacter(units[position]), budget > 0 { position += 1; budget -= 1 }
            let name = String(decoding: units[nameStart..<position], as: UTF16.self)
            var quote: UInt16?
            var last: UInt16 = 0
            while position < limit, budget > 0 {
                budget -= 1
                let unit = units[position]
                position += 1
                if let current = quote { if unit == current { quote = nil } }
                else if unit == 34 || unit == 39 { quote = unit }
                else if unit == 62 { break }
                if !isSpace(unit) { last = unit }
            }
            guard position <= limit, position > 0, units[position - 1] == 62, quote == nil else { return nil }
            if closing {
                guard stack.last == name else { return nil }
                stack.removeLast()
            } else if last != 47 {
                guard stack.count < 128 else { return nil }
                stack.append(name)
            }
            if stack.isEmpty { return position }
        }
        return nil
    }

    private static func formatXML(_ text: String) -> String? {
        guard !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"),
              let document = try? XMLDocument(xmlString: text, options: [.nodeLoadExternalEntitiesNever, .nodePreserveAll]),
              let root = document.rootElement() else { return nil }
        // Pretty-printing mixed XML content can insert significant spaces into
        // sentences. Keep those documents and xml:space content exactly as logged.
        func preservesText(_ element: XMLElement) -> Bool {
            if element.attribute(forName: "xml:space")?.stringValue == "preserve" { return true }
            let children = element.children ?? []
            if children.contains(where: { $0.kind == .element }),
               children.contains(where: { $0.kind == .text && !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return true }
            return children.compactMap { $0 as? XMLElement }.contains(where: preservesText)
        }
        if preservesText(root) { return text }
        var prefix = ""
        if ["<?xml ", "<?xml\t", "<?xml\n", "<?xml\r"].contains(where: { text.hasPrefix($0) }), let end = text.range(of: "?>") {
            prefix = String(text[..<end.upperBound]) + "\n"
        }
        let output = prefix + (document.children ?? []).filter { [.element, .comment, .processingInstruction].contains($0.kind) }
            .map { $0.xmlString(options: [.nodePrettyPrint]) }.joined(separator: "\n")
        return output.utf16.count <= outputLimit ? output : nil
    }

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 32 || unit == 9 || unit == 10 || unit == 13 }
    private static func isNameStart(_ unit: UInt16) -> Bool {
        (65...90).contains(unit) || (97...122).contains(unit) || unit == 95 || unit == 58 || unit >= 128
    }
    private static func isNameCharacter(_ unit: UInt16) -> Bool { isNameStart(unit) || (48...57).contains(unit) || unit == 45 || unit == 46 }
}
