import Foundation

/// A skill's file, taken apart for reading.
///
/// A skill file is Markdown that opens with a YAML block between `---` lines
/// (name, description, version, …). That block is settings, not prose: it is
/// lifted out into `fields`, and `body` is the instructions that remain.
nonisolated struct BrainSkillDocument: Hashable, Sendable {
    struct Field: Hashable, Sendable, Identifiable {
        var key: String
        var value: String
        var id: String { key }
    }

    /// The top-level settings that have a plain value, in file order.
    var fields: [Field]
    /// The instructions, without the settings block.
    var body: String

    init(_ content: String) {
        let text = content.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let open = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              Self.isFence(lines[open]),
              let close = lines[(open + 1)...].firstIndex(where: { Self.isFence($0) || $0.trimmingCharacters(in: .whitespaces) == "..." })
        else {
            fields = []
            body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        fields = Self.parseFields(Array(lines[(open + 1)..<close]))
        body = lines[(close + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func value(_ key: String) -> String? {
        fields.first { $0.key == key }?.value
    }

    /// The settings worth showing a person, with a readable key for each.
    var readableFields: [Field] {
        let wanted: [(key: String, label: String)] = [
            ("name", "Name"), ("title", "Title"), ("description", "Description"), ("version", "Version"),
            ("author", "Author"), ("license", "License"), ("platforms", "Works on"),
        ]
        return wanted.compactMap { item in
            guard let value = value(item.key), !value.isEmpty else { return nil }
            return Field(key: item.label, value: item.key == "platforms" ? Self.platformNames(value) : value)
        }
    }

    // MARK: Front matter

    private static func isFence(_ line: String) -> Bool {
        line.hasPrefix("---") && line.trimmingCharacters(in: .whitespaces) == "---"
    }

    /// Reads the top-level `key: value` pairs. Nested maps (such as `metadata:`) are skipped.
    private static func parseFields(_ lines: [String]) -> [Field] {
        var fields: [Field] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard let first = line.first, first.isLetter || first == "_", let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            guard key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { continue }
            let inline = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)

            // Everything indented under the key belongs to it.
            var nested: [String] = []
            while index < lines.count {
                let next = lines[index]
                let isBlank = next.trimmingCharacters(in: .whitespaces).isEmpty
                guard isBlank || next.first == " " || next.first == "\t" || (inline.isEmpty && next.hasPrefix("- ")) else { break }
                nested.append(next)
                index += 1
            }

            if let value = scalar(inline: inline, nested: nested), !value.isEmpty {
                fields.append(Field(key: key, value: value))
            }
        }
        return fields
    }

    private static func scalar(inline: String, nested: [String]) -> String? {
        let nestedText = nested.map { $0.trimmingCharacters(in: .whitespaces) }
        if inline.isEmpty {
            // A block list ("- a") reads as a list; anything else is a nested map.
            let items = nestedText.filter { !$0.isEmpty }
            guard !items.isEmpty, items.allSatisfy({ $0.hasPrefix("- ") }) else { return nil }
            return items.map { unquote(String($0.dropFirst(2))) }.joined(separator: ", ")
        }
        if inline.hasPrefix("|") || inline.hasPrefix(">") {
            return fold(nestedText)
        }
        if inline.hasPrefix("["), inline.hasSuffix("]") {
            return inline.dropFirst().dropLast().split(separator: ",").map { unquote(String($0)) }
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if inline.hasPrefix("{") { return nil }
        // A plain or quoted value may run on over indented lines.
        let joined = ([inline] + nestedText.filter { !$0.isEmpty }).joined(separator: " ")
        return unquote(joined)
    }

    /// Joins hard-wrapped lines into paragraphs.
    private static func fold(_ lines: [String]) -> String {
        var paragraphs: [[String]] = [[]]
        for line in lines {
            if line.isEmpty {
                if !(paragraphs.last?.isEmpty ?? true) { paragraphs.append([]) }
            } else {
                paragraphs[paragraphs.count - 1].append(line)
            }
        }
        return paragraphs.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }.joined(separator: "\n\n")
    }

    private static func unquote(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast())
            return text.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") {
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        // An unquoted value ends at a trailing comment.
        if let comment = text.range(of: " #") { text = String(text[..<comment.lowerBound]) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func platformNames(_ value: String) -> String {
        let names = ["macos": "macOS", "linux": "Linux", "windows": "Windows", "ios": "iOS", "android": "Android"]
        return value.split(separator: ",").map { item in
            let key = item.trimmingCharacters(in: .whitespaces)
            return names[key.lowercased()] ?? key
        }.joined(separator: ", ")
    }

    // MARK: Pieces for lazy rendering

    /// The instructions cut into pieces that each render on their own, so a
    /// very long file is laid out as it scrolls into view instead of all at once.
    ///
    /// Cuts fall only where Markdown allows a clean break: before a heading,
    /// or (inside a section too long to be one piece) at a blank line between
    /// plain paragraphs. Never inside a code fence, a list or a table.
    static func pieces(of markdown: String, limit: Int = 5000) -> [String] {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var pieces: [String] = []
        var current: [String] = []
        var currentLength = 0
        var fence: (mark: Character, length: Int)?
        var previousContent = ""

        func flush() {
            let text = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { pieces.append(text) }
            current = []
            currentLength = 0
        }

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if let mark = fenceMark(trimmed), mark.mark == open.mark, mark.length >= open.length, mark.isBare { fence = nil }
            } else if let mark = fenceMark(trimmed) {
                fence = (mark.mark, mark.length)
            } else if isHeading(line) {
                flush()
            } else if trimmed.isEmpty, currentLength > limit, index + 1 < lines.count,
                      isPlainParagraphStart(lines[index + 1]), isPlainParagraphStart(previousContent) {
                flush()
            }
            current.append(line)
            currentLength += line.count + 1
            if !trimmed.isEmpty { previousContent = line }
        }
        flush()
        return pieces
    }

    private static func isHeading(_ line: String) -> Bool {
        guard line.hasPrefix("#") else { return false }
        let marks = line.prefix { $0 == "#" }
        return marks.count <= 6 && line.dropFirst(marks.count).first == " "
    }

    private static func fenceMark(_ trimmed: String) -> (mark: Character, length: Int, isBare: Bool)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let run = trimmed.prefix { $0 == first }
        guard run.count >= 3 else { return nil }
        return (first, run.count, trimmed.count == run.count)
    }

    /// A line that begins ordinary prose: not indented, not a list item, table row or quote.
    private static func isPlainParagraphStart(_ line: String) -> Bool {
        guard let first = line.first, !first.isWhitespace, !"-*+>|".contains(first) else { return false }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, let after = line.dropFirst(digits.count).first, after == "." || after == ")" { return false }
        return true
    }
}
