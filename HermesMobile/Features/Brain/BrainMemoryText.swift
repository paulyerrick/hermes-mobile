import Foundation
import HermesKit

/// How one memory reads on screen.
///
/// Hermes stores a memory as one piece of text. The `title` the Mac sends is
/// only that text's first line cut at 80 characters, so showing title and body
/// together would say the same words twice. This picks out a real heading when
/// the memory has one ("Family: …", a short opening sentence, a first line of
/// its own) and otherwise lets the text stand alone.
nonisolated struct BrainMemoryText: Hashable, Sendable {
    /// A short heading taken from the memory's own words, or nil when it has none.
    var headline: String?
    /// The rest of the memory: all of it when there is no headline.
    var detail: String
    /// How many leading characters of the full text the heading covers (its
    /// separator included), so the full text can be shown with its opening emphasized.
    var leadLength: Int

    init(_ card: MemoryCard) {
        self.init(title: card.title, body: card.body)
    }

    init(title: String, body: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let given = Self.cleanTitle(title)

        guard !text.isEmpty else {
            self.init(headline: nil, detail: given, leadLength: 0)
            return
        }
        // A title that is not just the opening of the text is a real title.
        if !given.isEmpty, !Self.normalized(text).hasPrefix(Self.normalized(given)) {
            self.init(headline: given, detail: text, leadLength: 0)
            return
        }
        self = Self.firstLineHeading(text) ?? Self.label(text) ?? Self.openingSentence(text)
            ?? BrainMemoryText(headline: nil, detail: text, leadLength: 0)
    }

    private init(headline: String?, detail: String, leadLength: Int) {
        self.headline = headline
        self.detail = detail
        self.leadLength = leadLength
    }

    /// True when `query` appears in the memory's words.
    static func matches(_ card: MemoryCard, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return card.body.localizedStandardContains(needle) || card.title.localizedStandardContains(needle)
    }

    /// The first words of a memory, for naming it in a confirmation.
    static func name(of card: MemoryCard, limit: Int = 48) -> String {
        let text = BrainMemoryText(card)
        let words = (text.headline ?? text.detail).replacingOccurrences(of: "\n", with: " ")
        guard words.count > limit else { return words }
        let cut = words.prefix(limit)
        let trimmed = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return String(trimmed).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    // MARK: The three shapes a heading takes

    /// "Heading\nthe rest…": a short first line standing on its own.
    private static func firstLineHeading(_ text: String) -> BrainMemoryText? {
        guard let newline = text.firstIndex(of: "\n") else { return nil }
        let first = text[..<newline]
        let rest = text[newline...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard first.count <= 60, !rest.isEmpty else { return nil }
        let heading = cleanTitle(String(first))
        guard !heading.isEmpty else { return nil }
        return BrainMemoryText(headline: trimColon(heading), detail: rest, leadLength: first.count)
    }

    /// "Label: the rest…": a short name for what follows.
    private static func label(_ text: String) -> BrainMemoryText? {
        guard let colon = text.range(of: ": ") else { return nil }
        let label = text[..<colon.lowerBound]
        let rest = text[colon.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...40).contains(label.count), !rest.isEmpty, !label.contains("\n") else { return nil }
        // A label names something; it is not a sentence or a list of its own.
        for mark in [". ", "; ", "? ", "! ", " — ", " - ", " = ", ", "] where label.contains(mark) { return nil }
        guard label.split(separator: " ").count <= 5 else { return nil }
        return BrainMemoryText(
            headline: String(label), detail: rest, leadLength: text.distance(from: text.startIndex, to: colon.lowerBound) + 1)
    }

    /// "A short opening sentence. The rest…"
    private static func openingSentence(_ text: String) -> BrainMemoryText? {
        var searchFrom = text.startIndex
        while let stop = text[searchFrom...].firstIndex(where: { ".!?".contains($0) }) {
            let length = text.distance(from: text.startIndex, to: stop)
            guard length <= 64 else { return nil }
            let after = text.index(after: stop)
            searchFrom = after
            guard after < text.endIndex, text[after] == " " else { continue }
            let sentence = text[..<stop]
            guard sentence.split(separator: " ").count >= 2, !endsInAbbreviation(sentence), !sentence.contains("\n") else { continue }
            let rest = text[after...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rest.isEmpty else { return nil }
            // Keep a question or exclamation mark; a full stop adds nothing to a heading.
            let heading = text[stop] == "." ? String(sentence) : String(text[...stop])
            return BrainMemoryText(headline: heading, detail: rest, leadLength: length + 1)
        }
        return nil
    }

    private static let abbreviations: Set<String> = [
        "e.g", "i.e", "etc", "vs", "dr", "mr", "mrs", "ms", "st", "no", "approx", "inc", "ltd", "jr", "sr", "a.m", "p.m",
    ]

    private static func endsInAbbreviation(_ sentence: Substring) -> Bool {
        guard let last = sentence.split(separator: " ").last else { return false }
        let word = last.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "(\"'“‘"))
        return word.count == 1 || abbreviations.contains(word)
    }

    // MARK: Helpers

    /// The Mac's title without its Markdown heading marks and cut-off ellipsis.
    private static func cleanTitle(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("#") { text.removeFirst() }
        if text.hasSuffix("…") { text.removeLast() }
        while text.hasSuffix("...") { text.removeLast(3) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trimColon(_ text: String) -> String {
        text.hasSuffix(":") ? String(text.dropLast()).trimmingCharacters(in: .whitespaces) : text
    }

    private static func normalized(_ text: String) -> String {
        var text = text
        while text.hasPrefix("#") || text.hasPrefix(" ") { text.removeFirst() }
        return text
    }
}

/// When a memory was learned, as far as Hermes can say.
///
/// Hermes keeps each kind of memory in one file and reports that file's last
/// change as every entry's time (plus the entry's position, which is what puts
/// them in order). So the honest reading is "no later than", not "on".
nonisolated enum BrainMemoryWhen {
    static func learned(_ date: Date?) -> String {
        guard let date else { return "Not recorded" }
        return "On or before \(date.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    /// Newest first. Memories with no time keep their place at the end.
    static func newestFirst(_ cards: [MemoryCard]) -> [MemoryCard] {
        cards.enumerated().sorted { a, b in
            switch (a.element.timestamp, b.element.timestamp) {
            case let (x?, y?) where x != y: x > y
            case (.some, nil): true
            case (nil, .some): false
            default: a.offset > b.offset
            }
        }.map(\.element)
    }
}
