import SwiftUI
import UIKit

/// Markdown rendered as native SwiftUI text: paragraphs with inline styles and
/// tappable links, headings, bulleted / numbered / nested / task lists, block
/// quotes, rules, fenced code blocks (with a language label and a copy button)
/// and simple tables.
///
///     MarkdownText(reply.text)
///     MarkdownText(skill.content, isSelectable: false)   // when the caller owns the long-press
///
/// It copes with half-finished Markdown, so it can render a reply while it
/// streams in: an unclosed code fence shows as code so far, a table shows as
/// soon as its header rule arrives. The text is split into blocks once per text
/// change (not per frame), and blocks that did not change are not rebuilt.
struct MarkdownText: View {
    private let markdown: String
    private let isSelectable: Bool
    @State private var cache = MarkdownParseCache()

    /// - Parameters:
    ///   - markdown: the Markdown source.
    ///   - isSelectable: when true (the default) a long press on a piece of text offers Copy.
    init(_ markdown: String, isSelectable: Bool = true) {
        self.markdown = markdown
        self.isSelectable = isSelectable
    }

    var body: some View {
        MarkdownBlockStack(blocks: cache.blocks(for: markdown))
            .equatable()
            .modifier(MarkdownSelection(isEnabled: isSelectable))
    }
}

/// Remembers the blocks of the last text it was asked about, so a view that is
/// re-evaluated with the same text does not parse it again.
private final class MarkdownParseCache {
    private var source: String?
    private var blocks: [MarkdownBlock] = []

    func blocks(for markdown: String) -> [MarkdownBlock] {
        if source != markdown {
            source = markdown
            blocks = MarkdownBlockParser.parse(markdown)
        }
        return blocks
    }
}

private struct MarkdownSelection: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.textSelection(.enabled)
        } else {
            content.textSelection(.disabled)
        }
    }
}

// MARK: - Blocks

/// One block of a Markdown document. Text fields hold inline Markdown source.
nonisolated enum MarkdownBlock: Hashable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case list(MarkdownList)
    case quote([MarkdownBlock])
    case rule
    case code(MarkdownCodeBlock)
    case table(MarkdownTable)
}

nonisolated struct MarkdownList: Hashable, Sendable {
    var items: [MarkdownListItem]
}

nonisolated struct MarkdownListItem: Hashable, Sendable {
    enum Marker: Hashable, Sendable {
        case bullet
        case number(Int)
        case task(done: Bool)
    }

    var marker: Marker
    /// The item's content: usually one paragraph, sometimes a nested list or a code block too.
    var blocks: [MarkdownBlock]
}

nonisolated struct MarkdownCodeBlock: Hashable, Sendable {
    /// The fence's info string (`swift`, `bash`), nil when there is none.
    var language: String?
    var code: String
    /// False while the closing fence has not arrived (a reply still streaming).
    var isClosed: Bool
}

nonisolated struct MarkdownTable: Hashable, Sendable {
    enum Alignment: Hashable, Sendable { case leading, center, trailing }

    var header: [String]
    var alignments: [Alignment]
    /// Every row has exactly `header.count` cells.
    var rows: [[String]]
}

// MARK: - Parser

/// Splits Markdown into blocks. Pure: text in, values out, no views and no state.
///
/// It follows CommonMark where chat replies depend on it and is lenient where
/// models are sloppy (two-space nested lists, a table straight after a
/// sentence, a fence that is still open). Indented code blocks and raw HTML are
/// not supported; they come out as ordinary text.
nonisolated enum MarkdownBlockParser {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return blocks(in: lines[...])
    }

    private static func blocks(in lines: ArraySlice<Substring>) -> [MarkdownBlock] {
        var output: [MarkdownBlock] = []
        var paragraph: [Substring] = []
        var index = lines.startIndex

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            output.append(.paragraph(joined(paragraph, separator: "\n")))
            paragraph.removeAll()
        }

        while index < lines.endIndex {
            let line = lines[index]

            if isBlank(line) {
                flushParagraph()
                index += 1
                continue
            }

            if let fence = Fence(opening: line) {
                flushParagraph()
                var body: [Substring] = []
                var isClosed = false
                index += 1
                while index < lines.endIndex {
                    if fence.isClosed(by: lines[index]) {
                        isClosed = true
                        index += 1
                        break
                    }
                    body.append(dropIndent(lines[index], upTo: fence.indent))
                    index += 1
                }
                output.append(.code(MarkdownCodeBlock(language: fence.language, code: body.joined(separator: "\n"), isClosed: isClosed)))
                continue
            }

            if let heading = heading(line) {
                flushParagraph()
                output.append(heading)
                index += 1
                continue
            }

            // A rule of = or - straight under text turns that text into a heading.
            if !paragraph.isEmpty, let level = setextLevel(line) {
                output.append(.heading(level: level, text: joined(paragraph, separator: " ")))
                paragraph.removeAll()
                index += 1
                continue
            }

            if isRule(line) {
                flushParagraph()
                output.append(.rule)
                index += 1
                continue
            }

            if isQuote(line) {
                flushParagraph()
                var quoted: [Substring] = []
                var lastWasText = false
                while index < lines.endIndex {
                    let candidate = lines[index]
                    if isQuote(candidate) {
                        let stripped = stripQuoteMarker(candidate)
                        quoted.append(stripped)
                        lastWasText = !isBlank(stripped)
                    } else if lastWasText, !isBlank(candidate), !startsBlock(candidate) {
                        quoted.append(candidate)  // a lazy continuation line
                    } else {
                        break
                    }
                    index += 1
                }
                output.append(.quote(blocks(in: quoted[...])))
                continue
            }

            if let marker = ListMarker(line), paragraph.isEmpty || marker.canInterruptParagraph {
                flushParagraph()
                let (list, next) = list(in: lines, from: index, first: marker)
                output.append(.list(list))
                index = next
                continue
            }

            if isTableStart(at: index, in: lines) {
                flushParagraph()
                let (table, next) = table(in: lines, from: index)
                output.append(.table(table))
                index = next
                continue
            }

            paragraph.append(line)
            index += 1
        }
        flushParagraph()
        return output
    }

    // MARK: Lines

    private static func isBlank(_ line: Substring) -> Bool {
        line.allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// The width of the leading whitespace, counting a tab as four columns.
    private static func leadingColumns(_ line: Substring) -> Int {
        var columns = 0
        for character in line {
            if character == " " {
                columns += 1
            } else if character == "\t" {
                columns += 4
            } else {
                break
            }
        }
        return columns
    }

    /// Removes up to `columns` of leading whitespace.
    private static func dropIndent(_ line: Substring, upTo columns: Int) -> Substring {
        var remaining = columns
        var rest = line
        while remaining > 0, let first = rest.first {
            if first == " " {
                remaining -= 1
            } else if first == "\t" {
                remaining -= 4
            } else {
                break
            }
            rest = rest.dropFirst()
        }
        return rest
    }

    private static func trimmed(_ line: Substring) -> Substring {
        var rest = line.drop(while: { $0 == " " || $0 == "\t" })
        while let last = rest.last, last == " " || last == "\t" { rest = rest.dropLast() }
        return rest
    }

    private static func joined(_ lines: [Substring], separator: String) -> String {
        lines.map { String(trimmed($0)) }.joined(separator: separator)
    }

    // MARK: Fences

    private struct Fence {
        var character: Character
        var length: Int
        var indent: Int
        var language: String?

        init?(opening line: Substring) {
            let body = line.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = body.first, first == "`" || first == "~" else { return nil }
            let run = body.prefix(while: { $0 == first })
            guard run.count >= 3 else { return nil }
            let info = trimmed(body.dropFirst(run.count))
            // ```code``` on one line is inline code, not a fence.
            if first == "`", info.contains("`") { return nil }
            character = first
            length = run.count
            indent = leadingColumns(line)
            // The info string may carry attributes after the language ("swift title=…").
            language = info.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "{" || $0 == "," }).first.map(String.init)
        }

        func isClosed(by line: Substring) -> Bool {
            let body = trimmed(line)
            return body.count >= length && body.allSatisfy { $0 == character }
        }
    }

    // MARK: Headings and rules

    private static func heading(_ line: Substring) -> MarkdownBlock? {
        let body = trimmed(line)
        let hashes = body.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = body.dropFirst(hashes.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = trimmed(rest)
        // "## Title ##" closes with hashes too.
        let closing = text.reversed().prefix(while: { $0 == "#" }).count
        if closing > 0 {
            let withoutClosing = text.dropLast(closing)
            if withoutClosing.isEmpty || withoutClosing.last == " " { text = trimmed(withoutClosing) }
        }
        return .heading(level: hashes.count, text: String(text))
    }

    private static func setextLevel(_ line: Substring) -> Int? {
        let body = trimmed(line)
        guard body.count >= 3, let first = body.first, first == "=" || first == "-", body.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    private static func isRule(_ line: Substring) -> Bool {
        let marks = line.filter { $0 != " " && $0 != "\t" }
        guard marks.count >= 3, let first = marks.first, first == "-" || first == "*" || first == "_" else { return false }
        return marks.allSatisfy { $0 == first }
    }

    // MARK: Quotes

    private static func isQuote(_ line: Substring) -> Bool {
        leadingColumns(line) <= 3 && trimmed(line).first == ">"
    }

    private static func stripQuoteMarker(_ line: Substring) -> Substring {
        var rest = line.drop(while: { $0 == " " || $0 == "\t" }).dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return rest
    }

    /// True for a line that begins a block of its own, so it ends a paragraph above it.
    private static func startsBlock(_ line: Substring) -> Bool {
        if Fence(opening: line) != nil || heading(line) != nil || isRule(line) || isQuote(line) { return true }
        if let marker = ListMarker(line) { return marker.canInterruptParagraph }
        return false
    }

    // MARK: Lists

    private struct ListMarker {
        /// Columns before the marker.
        var indent: Int
        /// The column the item's own text starts at.
        var contentColumn: Int
        /// The number of an ordered item; nil for a bullet.
        var number: Int?
        var rest: Substring

        var isOrdered: Bool { number != nil }
        /// CommonMark: only a non-empty bullet or a list starting at 1 may cut into a paragraph.
        var canInterruptParagraph: Bool { !isBlankRest && (number == nil || number == 1) }
        private var isBlankRest: Bool { rest.allSatisfy { $0 == " " || $0 == "\t" } }

        init?(_ line: Substring) {
            let indent = MarkdownBlockParser.leadingColumns(line)
            let body = line.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = body.first else { return nil }

            let markerWidth: Int
            if first == "-" || first == "*" || first == "+" {
                markerWidth = 1
                number = nil
            } else {
                let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
                guard !digits.isEmpty, digits.count <= 9, let value = Int(digits) else { return nil }
                let delimiter = body.dropFirst(digits.count).first
                guard delimiter == "." || delimiter == ")" else { return nil }
                markerWidth = digits.count + 1
                number = value
            }
            // The marker has to be followed by a space; "*bold*" and "1.5" are not list items.
            let afterMarker = body.dropFirst(markerWidth)
            guard let space = afterMarker.first, space == " " || space == "\t" else { return nil }
            self.indent = indent
            contentColumn = indent + markerWidth + 1
            rest = afterMarker.dropFirst()
        }
    }

    private static func list(in lines: ArraySlice<Substring>, from start: Int, first: ListMarker) -> (MarkdownList, Int) {
        var items: [MarkdownListItem] = []
        var index = start
        var marker = first
        let baseIndent = first.indent
        var hasMore = true

        while hasMore {
            hasMore = false
            var itemLines: [Substring] = [marker.rest]
            var pendingBlanks = 0
            index += 1

            while index < lines.endIndex {
                let line = lines[index]
                if isBlank(line) {
                    pendingBlanks += 1
                    index += 1
                    continue
                }
                // Indented under the item: its own content (more text, a nested list, a code block).
                if leadingColumns(line) >= baseIndent + 2 {
                    itemLines.append(contentsOf: repeatElement("", count: pendingBlanks))
                    pendingBlanks = 0
                    itemLines.append(dropIndent(line, upTo: marker.contentColumn))
                    index += 1
                    continue
                }
                if let next = ListMarker(line), next.isOrdered == first.isOrdered {
                    marker = next
                    hasMore = true
                    break
                }
                // Unindented text right under an item continues its paragraph.
                if pendingBlanks == 0, !startsBlock(line), !isTableStart(at: index, in: lines) {
                    itemLines.append(line)
                    index += 1
                    continue
                }
                break
            }

            var itemMarker: MarkdownListItem.Marker = first.number.map { .number($0 + items.count) } ?? .bullet
            if !first.isOrdered, let (done, text) = taskState(itemLines[0]) {
                itemMarker = .task(done: done)
                itemLines[0] = text
            }
            items.append(MarkdownListItem(marker: itemMarker, blocks: blocks(in: itemLines[...])))
        }
        return (MarkdownList(items: items), index)
    }

    /// "[ ] text" / "[x] text" at the start of a list item.
    private static func taskState(_ line: Substring) -> (done: Bool, text: Substring)? {
        let body = line.drop(while: { $0 == " " })
        guard body.count >= 3, body.first == "[" else { return nil }
        let mark = body.dropFirst().first
        guard body.dropFirst(2).first == "]", mark == " " || mark == "x" || mark == "X" else { return nil }
        let rest = body.dropFirst(3)
        guard rest.isEmpty || rest.first == " " else { return nil }
        return (mark != " ", rest.dropFirst())
    }

    // MARK: Tables

    private static func isTableStart(at index: Int, in lines: ArraySlice<Substring>) -> Bool {
        guard lines[index].contains("|"), index + 1 < lines.endIndex else { return false }
        return isTableDelimiter(lines[index + 1])
    }

    /// The rule under a table's header: "|---|:--:|". A rule that is still
    /// arriving ("|--") counts, so a streaming table shows up early.
    private static func isTableDelimiter(_ line: Substring) -> Bool {
        let body = trimmed(line)
        guard body.contains("-"), body.contains("|") else { return false }
        return body.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " || $0 == "\t" }
    }

    private static func table(in lines: ArraySlice<Substring>, from start: Int) -> (MarkdownTable, Int) {
        let header = cells(of: lines[start])
        let rules = cells(of: lines[start + 1])
        let alignments: [MarkdownTable.Alignment] = header.indices.map { column in
            guard column < rules.count else { return .leading }
            let rule = rules[column]
            switch (rule.hasPrefix(":"), rule.hasSuffix(":")) {
            case (true, true): return .center
            case (false, true): return .trailing
            default: return .leading
            }
        }

        var rows: [[String]] = []
        var index = start + 2
        while index < lines.endIndex {
            let line = lines[index]
            guard !isBlank(line), line.contains("|"), Fence(opening: line) == nil else { break }
            var row = cells(of: line)
            if row.count < header.count { row.append(contentsOf: repeatElement("", count: header.count - row.count)) }
            rows.append(Array(row.prefix(header.count)))
            index += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), index)
    }

    /// Splits a table row on its pipes, leaving escaped pipes and pipes inside code spans alone.
    private static func cells(of line: Substring) -> [String] {
        var body = trimmed(line)
        if body.first == "|" { body = body.dropFirst() }
        if body.last == "|", !body.hasSuffix("\\|") { body = body.dropLast() }

        var cells: [String] = []
        var current = ""
        var inCode = false
        var isEscaped = false
        for character in body {
            if isEscaped {
                if character != "|" { current.append("\\") }
                current.append(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "`" {
                inCode.toggle()
                current.append(character)
            } else if character == "|", !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if isEscaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

// MARK: - Inline text

/// Turns a block's inline Markdown (bold, italic, code, strikethrough, links)
/// into an `AttributedString` that `Text` draws and makes tappable.
enum MarkdownInline {
    private static let options = AttributedString.MarkdownParsingOptions(
        allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible)

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func attributed(_ source: String) -> AttributedString {
        var text = source
        if text.contains("<br") { text = text.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n") }
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }

        let codeRanges = result.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for range in codeRanges { result[range].swiftUI.backgroundColor = Color.hermesSurfaceSunken }
        linkBareURLs(in: &result)
        return result
    }

    /// Makes a bare "https://…" tappable; Markdown itself only links `[text](url)` and `<url>`.
    private static func linkBareURLs(in text: inout AttributedString) {
        let plain = String(text.characters)
        guard plain.contains("://"), let linkDetector else { return }
        for match in linkDetector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let range = Range<AttributedString.Index>(match.range, in: text)
            else { continue }
            let isTaken = text[range].runs.contains { $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true }
            if !isTaken { text[range].link = url }
        }
    }
}

// MARK: - Block views

nonisolated enum MarkdownTone: Hashable, Sendable {
    case primary
    /// Inside a block quote: one step quieter.
    case quoted

    var ink: Color { self == .primary ? .hermesInk : .hermesInkSecondary }
}

private struct MarkdownBlockStack: View, Equatable {
    let blocks: [MarkdownBlock]
    var tone: MarkdownTone = .primary
    var spacing: CGFloat = Spacing.md

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.blocks == rhs.blocks && lhs.tone == rhs.tone && lhs.spacing == rhs.spacing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            // Blocks only ever change at the end while a reply streams, so position is a stable identity.
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                MarkdownBlockView(block: block, tone: tone, isFirst: index == 0)
                    .equatable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlockView: View, Equatable {
    let block: MarkdownBlock
    let tone: MarkdownTone
    let isFirst: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.block == rhs.block && lhs.tone == rhs.tone && lhs.isFirst == rhs.isFirst
    }

    var body: some View {
        switch block {
        case .paragraph(let text):
            Text(MarkdownInline.attributed(text))
                .font(.hermesBody)
                .foregroundStyle(tone.ink)
                .lineSpacing(Spacing.xxs)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .heading(let level, let text):
            Text(MarkdownInline.attributed(text))
                .font(Self.headingFont(level))
                .foregroundStyle(tone.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, isFirst ? 0 : Spacing.xs)
                .accessibilityAddTraits(.isHeader)

        case .list(let list):
            MarkdownListView(list: list, tone: tone)

        case .quote(let blocks):
            HStack(alignment: .top, spacing: Spacing.md) {
                RoundedRectangle(cornerRadius: Spacing.xxs, style: .continuous)
                    .fill(.hermesHairline)
                    .frame(width: Spacing.xs)
                MarkdownBlockStack(blocks: blocks, tone: .quoted, spacing: Spacing.sm)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .rule:
            Hairline()
                .padding(.vertical, Spacing.xs)

        case .code(let code):
            MarkdownCodeBlockView(block: code)

        case .table(let table):
            MarkdownTableView(table: table, tone: tone)
        }
    }

    private static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .hermesTitle
        case 2: .hermesTitle3
        case 3: .hermesHeadline
        default: .hermesSubheadline.weight(.semibold)
        }
    }
}

private struct MarkdownListView: View {
    let list: MarkdownList
    let tone: MarkdownTone

    /// The widest number in the list, so every item's text starts at the same edge.
    private var widestNumber: String {
        let largest = list.items.compactMap { item -> Int? in
            if case .number(let value) = item.marker { value } else { nil }
        }.max()
        return largest.map { "\($0)." } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    marker(item.marker)
                    MarkdownBlockStack(blocks: item.blocks, tone: tone, spacing: Spacing.sm)
                }
            }
        }
    }

    @ViewBuilder private func marker(_ marker: MarkdownListItem.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•")
                .font(.hermesBody)
                .foregroundStyle(.hermesInkTertiary)
                .accessibilityHidden(true)
        case .number(let value):
            Text(verbatim: widestNumber)
                .hidden()
                .overlay(alignment: .trailing) { Text(verbatim: "\(value).") }
                .font(.hermesBody)
                .monospacedDigit()
                .foregroundStyle(.hermesInkSecondary)
        case .task(let done):
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .font(.hermesBody)
                .foregroundStyle(done ? Color.hermesAccent : Color.hermesInkTertiary)
                .accessibilityLabel(done ? "Done" : "Not done")
        }
    }
}

private struct MarkdownCodeBlockView: View {
    let block: MarkdownCodeBlock
    @State private var didCopy = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: block.language ?? "")
                    .font(.hermesLabel)
                    .foregroundStyle(.hermesInkTertiary)
                    .lineLimit(1)
                Spacer(minLength: Spacing.sm)
                Button(action: copy) {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            // At the largest sizes there is no room for the word beside the language.
                            copyLabel.labelStyle(.iconOnly)
                        } else {
                            copyLabel.labelStyle(.titleAndIcon)
                        }
                    }
                    .font(.hermesLabel)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(didCopy ? Color.hermesOK : Color.hermesInkSecondary)
                    .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(didCopy ? "Copied" : "Copy code")
            }
            .padding(.leading, Spacing.md)
            .padding(.trailing, Spacing.md)
            // The button keeps a full-size tap target without making the header that tall.
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? Spacing.xs : -Spacing.xs)

            ScrollView(.horizontal) {
                Text(verbatim: block.code)
                    .font(.hermesMonoSmall)
                    .foregroundStyle(.hermesInk)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, Spacing.md)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.6))
            didCopy = false
        }
    }

    private var copyLabel: some View {
        Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
    }

    private func copy() {
        UIPasteboard.general.string = block.code
        didCopy = true
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable
    let tone: MarkdownTone

    /// A generous width for one character of subheadline text; scales with Dynamic Type.
    @ScaledMetric(relativeTo: .subheadline) private var characterWidth: CGFloat = 9
    @ScaledMetric(relativeTo: .subheadline) private var narrowestColumn: CGFloat = 44
    @ScaledMetric(relativeTo: .subheadline) private var widestColumn: CGFloat = 230

    /// Text width per column, sized from its longest cell and capped so prose cells wrap.
    private var columnWidths: [CGFloat] {
        table.header.indices.map { column in
            let cells = [table.header[column]] + table.rows.map { $0[column] }
            let longest = cells.map(Self.displayLength).max() ?? 0
            return min(max(CGFloat(longest) * characterWidth, narrowestColumn), widestColumn)
        }
    }

    var body: some View {
        let widths = columnWidths
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                row(table.header, widths: widths, isHeader: true)
                    .background(.hermesSurfaceSunken)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, cells in
                    row(cells, widths: widths, isHeader: false)
                        .overlay(alignment: .top) { Hairline() }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(.hermesHairline))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func row(_ cells: [String], widths: [CGFloat], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { column, cell in
                Text(MarkdownInline.attributed(cell))
                    .font(isHeader ? .hermesSubheadline.weight(.semibold) : .hermesSubheadline)
                    .foregroundStyle(tone.ink)
                    .multilineTextAlignment(Self.textAlignment(table.alignments[column]))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: widths[column], alignment: Self.frameAlignment(table.alignments[column]))
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.sm)
            }
        }
    }

    /// The length of a cell as it will read, ignoring the Markdown marks around it.
    private static func displayLength(_ cell: String) -> Int {
        cell.split(separator: "\n").map { line in
            line.filter { $0 != "*" && $0 != "`" && $0 != "_" }.count
        }.max() ?? 0
    }

    private static func textAlignment(_ alignment: MarkdownTable.Alignment) -> TextAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private static func frameAlignment(_ alignment: MarkdownTable.Alignment) -> SwiftUI.Alignment {
        switch alignment {
        case .leading: .topLeading
        case .center: .top
        case .trailing: .topTrailing
        }
    }
}

// MARK: - Self-check and previews

#if DEBUG
extension MarkdownBlockParser {
    /// Runs the parser over representative inputs and returns what went wrong
    /// (empty when everything passes). There is no test target, so this runs
    /// from the preview below and from the Threads tab's `markdown` debug route.
    static func selfCheckFailures() -> [String] {
        var failures: [String] = []
        func check(_ name: String, _ input: String, _ expected: [MarkdownBlock]) {
            let actual = parse(input)
            if actual != expected { failures.append("\(name): expected \(expected), got \(actual)") }
        }
        func item(_ marker: MarkdownListItem.Marker, _ blocks: MarkdownBlock...) -> MarkdownListItem {
            MarkdownListItem(marker: marker, blocks: blocks)
        }
        func list(_ items: MarkdownListItem...) -> MarkdownBlock { .list(MarkdownList(items: items)) }
        func code(_ language: String?, _ text: String, closed: Bool = true) -> MarkdownBlock {
            .code(MarkdownCodeBlock(language: language, code: text, isClosed: closed))
        }

        check("empty", "", [])
        check("paragraphs", "One\ntwo\n\nThree", [.paragraph("One\ntwo"), .paragraph("Three")])
        check("headings", "# Title\n## Sub ##\n#nope", [.heading(level: 1, text: "Title"), .heading(level: 2, text: "Sub"), .paragraph("#nope")])
        check("setext", "Title\n===\nbody", [.heading(level: 1, text: "Title"), .paragraph("body")])
        check("rule", "a\n\n---\n\n* * *", [.paragraph("a"), .rule, .rule])
        check("bullets", "- one\n- two\n* not bold*", [list(item(.bullet, .paragraph("one")), item(.bullet, .paragraph("two")), item(.bullet, .paragraph("not bold*")))])
        check("emphasis is not a bullet", "*emphasis* and **bold**", [.paragraph("*emphasis* and **bold**")])
        check("numbered", "3. c\n4. d", [list(item(.number(3), .paragraph("c")), item(.number(4), .paragraph("d")))])
        check(
            "list after a sentence", "Steps:\n1. first\n2. second",
            [.paragraph("Steps:"), list(item(.number(1), .paragraph("first")), item(.number(2), .paragraph("second")))])
        check("a number in prose is not a list", "It was\n2024. A year.", [.paragraph("It was\n2024. A year.")])
        check(
            "nested", "- a\n  - b\n    - c\n- d",
            [list(
                item(.bullet, .paragraph("a"), list(item(.bullet, .paragraph("b"), list(item(.bullet, .paragraph("c")))))),
                item(.bullet, .paragraph("d")))])
        check(
            "nested under a number", "1. a\n   - b\n2. c",
            [list(item(.number(1), .paragraph("a"), list(item(.bullet, .paragraph("b")))), item(.number(2), .paragraph("c")))])
        check("tasks", "- [ ] todo\n- [x] done", [list(item(.task(done: false), .paragraph("todo")), item(.task(done: true), .paragraph("done")))])
        check("loose list", "- a\n\n- b", [list(item(.bullet, .paragraph("a")), item(.bullet, .paragraph("b")))])
        check("list then text", "- a\n\ntext", [list(item(.bullet, .paragraph("a"))), .paragraph("text")])
        check(
            "code inside an item", "1. run\n   ```sh\n   ls\n   ```\n2. done",
            [list(item(.number(1), .paragraph("run"), code("sh", "ls")), item(.number(2), .paragraph("done")))])
        check("quote", "> a\n> b\n\nc", [.quote([.paragraph("a\nb")]), .paragraph("c")])
        check("quote with a list", "> - a\n> - b", [.quote([list(item(.bullet, .paragraph("a")), item(.bullet, .paragraph("b")))])])
        check("fence", "```swift\nlet a = 1\n\n# not a heading\n```\nafter", [code("swift", "let a = 1\n\n# not a heading"), .paragraph("after")])
        check("tilde fence", "~~~\n```\n~~~", [code(nil, "```")])
        check("unclosed fence", "text\n```py\nprint(1)\n- not a list", [.paragraph("text"), code("py", "print(1)\n- not a list", closed: false)])
        check("fence still opening", "``", [.paragraph("``")])
        check("inline triple backticks", "```code``` inline", [.paragraph("```code``` inline")])
        check(
            "table", "| A | B |\n|:--|--:|\n| 1 | 2 |\n| 3 |\nafter",
            [.table(MarkdownTable(header: ["A", "B"], alignments: [.leading, .trailing], rows: [["1", "2"], ["3", ""]])), .paragraph("after")])
        check(
            "table after a sentence", "Here:\nA | B\n--|--\n`a|b` | c\\|d",
            [.paragraph("Here:"), .table(MarkdownTable(header: ["A", "B"], alignments: [.leading, .leading], rows: [["`a|b`", "c|d"]]))])
        check("table whose rule is arriving", "| A | B |\n|--", [.table(MarkdownTable(header: ["A", "B"], alignments: [.leading, .leading], rows: []))])
        check("table header alone", "| A | B |", [.paragraph("| A | B |")])
        check("windows line endings", "a\r\n\r\nb", [.paragraph("a"), .paragraph("b")])
        return failures
    }

    /// Asserts that `selfCheckFailures()` is empty.
    static func selfCheck() {
        let failures = selfCheckFailures()
        assert(failures.isEmpty, "MarkdownBlockParser self-check failed:\n" + failures.joined(separator: "\n"))
    }
}

/// A document that uses every construct `MarkdownText` supports.
nonisolated enum MarkdownSamples {
    static let everything = """
        # Weekly summary

        Hermes ran **12 scheduled jobs** this week, _all on time_, and answered ~~41~~ 43 messages. \
        Details are in the [run log](https://example.com/log) or at https://example.com/bare.

        ## What changed

        - Moved the morning brief to `06:30`
        - Added two memories:
          - Prefers short answers
          - Works from the studio on Fridays
        - Paused the backup job

        1. Check the gateway
        2. Restart it:
           ```bash
           hermes gateway restart
           ```
        3. Confirm it is back

        - [x] Rotate the token
        - [ ] Update the phone

        > Quiet weeks are good weeks.
        > Nothing needed your attention.

        ---

        ### Numbers

        | Job | Runs | Average | Notes |
        |:----|-----:|:-------:|:------|
        | Morning brief | 7 | 41s | Delivered to Telegram every day before seven |
        | Inbox sweep | 21 | 2m 03s | |
        | Backup | 4 | 12m | Paused on Thursday |

        ```swift
        struct Greeting {
            let name: String
            func text() -> String { "Hello, \\(name), this line is long enough to scroll sideways on a phone" }
        }
        ```

        #### Still streaming

        ```json
        {"status": "partial",
        """
}

#Preview("MarkdownText") {
    ScrollView {
        MarkdownText(MarkdownSamples.everything)
            .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}

#Preview("Markdown parser self-check") {
    let failures = MarkdownBlockParser.selfCheckFailures()
    return ScrollView {
        VStack(alignment: .leading, spacing: Spacing.md) {
            InlineBanner(
                failures.isEmpty ? .success : .error,
                failures.isEmpty ? "Parser self-check passed" : "\(failures.count) parser checks failed")
            ForEach(failures, id: \.self) { MonoBlock($0, wraps: true) }
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
#endif
