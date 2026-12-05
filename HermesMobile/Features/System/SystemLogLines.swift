import Foundation
import HermesKit

/// What a person calls each of Hermes's log files, and what is in it.
nonisolated enum SystemLogName {
    static func title(_ file: LogFile) -> String {
        switch file {
        case .agent: "Agent"
        case .errors: "Errors"
        case .gateway: "Service"
        case .gui: "App server"
        case .desktop: "Desktop app"
        case .update: "Updates"
        }
    }

    static func summary(_ file: LogFile) -> String {
        switch file {
        case .agent: "What Hermes did while answering and running jobs."
        case .errors: "Warnings and errors from every part of Hermes."
        case .gateway: "The bot service: messages in and out on each channel."
        case .gui: "The Hermes server that the desktop app and this phone talk to."
        case .desktop: "The Hermes desktop app on the Mac."
        case .update: "What the most recent updates printed."
        }
    }
}

nonisolated enum SystemLogLevel: Int, Hashable, Sendable {
    case debug, info, warning, error

    init?(word: Substring) {
        switch word {
        case "DEBUG": self = .debug
        case "INFO": self = .info
        case "WARNING", "WARN": self = .warning
        case "ERROR", "CRITICAL", "FATAL": self = .error
        default: return nil
        }
    }
}

/// The level choices the Logs screen offers. The Mac does the filtering, so it
/// reaches further back than the lines on screen.
nonisolated enum SystemLogLevelFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all, warnings, errors

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All levels"
        case .warnings: "Warnings and errors"
        case .errors: "Errors only"
        }
    }

    var shortTitle: String {
        switch self {
        case .all: "All levels"
        case .warnings: "Warnings"
        case .errors: "Errors"
        }
    }

    /// The backend's `level` parameter: the lowest level to keep, in capitals.
    var query: String? {
        switch self {
        case .all: nil
        case .warnings: "WARNING"
        case .errors: "ERROR"
        }
    }
}

/// One line of a log, split for display.
nonisolated struct SystemLogLine: Identifiable, Hashable, Sendable {
    /// Its position in the tail.
    let id: Int
    /// The whole line as Hermes wrote it, without its line ending. This is what Copy copies.
    let text: String
    /// What is drawn. A line that starts with a timestamp shows only the time of
    /// day (its date is the heading above it), so more of the message fits on a
    /// phone; an extremely long line is cut short.
    let shown: String
    /// The time of day at the front of `shown`, or nothing for a line without one.
    var time: Substring { shown.prefix(stampLength) }
    /// `shown` after its time, without the space that separated them.
    var message: Substring {
        let rest = shown.dropFirst(stampLength)
        return stampLength > 0 && rest.first == " " ? rest.dropFirst() : rest
    }
    /// How many characters were left off the end of `shown`.
    let hiddenCount: Int
    /// How many leading characters of `shown` are the time.
    let stampLength: Int
    /// The line's own level, or for a line without a timestamp (a traceback frame,
    /// the rest of a long message) the level of the record it belongs to.
    let level: SystemLogLevel?

    static func hiddenNote(_ count: Int) -> String {
        "  … \(count.formatted(.number)) more characters (Copy has the whole line)"
    }
}

/// One row on screen: a short line whole, or one piece of a long line wrapped to
/// the width of the screen.
///
/// Lines are wrapped here, by counting characters of the monospaced log font,
/// and not left to the text view. That way every row is one line of text and
/// exactly as tall as every other, which is what lets the list build only the
/// rows on screen and still know where the newest line is: a list of rows whose
/// heights it has to guess opens short of the end, or on an empty stretch.
nonisolated struct SystemLogRow: Identifiable, Hashable, Sendable {
    nonisolated struct ID: Hashable, Sendable {
        /// The line's position in the tail.
        let line: Int
        /// Which row of the line this is, from 0.
        let piece: Int
    }

    let id: ID
    /// The line's time of day, on its first row, when the times have a column of their own.
    let time: String
    /// How many leading characters of `text` are the time, when the time starts the row instead.
    let timeLength: Int
    let text: String
    let level: SystemLogLevel?
    /// A row saying how much of a very long line was left off.
    let isNote: Bool
    /// The whole line as Hermes wrote it: what Copy copies and VoiceOver reads.
    let line: String
}

/// The rows of one calendar day, under that day's heading.
nonisolated struct SystemLogRowDay: Identifiable, Hashable, Sendable {
    let id: Int
    let day: String?
    let rows: [SystemLogRow]
}

/// Wraps a tail's lines to a width given in monospaced columns.
nonisolated enum SystemLogWrap {
    /// The narrowest a row is ever wrapped to, however large the type.
    static let fewestColumns = 12

    /// - Parameters:
    ///   - columns: how many characters fit in a row's text.
    ///   - timeColumn: the times stand in a column of their own, beside the text.
    ///     Otherwise a line's time starts its first row.
    static func days(of tail: SystemLogTail, columns: Int, timeColumn: Bool) -> [SystemLogRowDay] {
        let columns = max(columns, fewestColumns)
        return tail.days.map { day in
            var rows: [SystemLogRow] = []
            rows.reserveCapacity(day.lines.count * 2)
            for line in day.lines {
                let time = String(line.time)
                let leadsWithTime = !timeColumn && !time.isEmpty
                let text = leadsWithTime ? time + " " + line.message : String(line.message)
                var pieces = Self.pieces(of: text, columns: columns).map { (text: $0, isNote: false) }
                if line.hiddenCount > 0 {
                    let note = SystemLogLine.hiddenNote(line.hiddenCount).trimmingCharacters(in: .whitespaces)
                    pieces += Self.pieces(of: note, columns: columns).map { (text: $0, isNote: true) }
                }
                for (index, piece) in pieces.enumerated() {
                    rows.append(SystemLogRow(
                        id: .init(line: line.id, piece: index), time: index == 0 && timeColumn ? time : "",
                        timeLength: index == 0 && leadsWithTime ? time.count : 0, text: piece.text,
                        level: line.level, isNote: piece.isNote, line: line.text))
                }
            }
            return SystemLogRowDay(id: day.id, day: day.day, rows: rows)
        }
    }

    /// Breaks `text` into pieces at most `columns` wide. It breaks after a space
    /// for choice; failing that after a `/` or a comma, so a long path breaks
    /// between its parts; failing that after a full stop, so a dotted module name
    /// does too; and only then in the middle of a word. A break that would leave
    /// its row less than half full gives way to a lesser kind that fills it, so a
    /// short word is not left alone on a row in front of a long path.
    /// Anything outside ASCII is counted double, which is what the widest glyphs take.
    /// The first piece keeps its leading spaces (a traceback's indentation); the
    /// spaces a break falls on are dropped.
    static func pieces(of text: String, columns: Int) -> [String] {
        let columns = max(columns, 1)
        var pieces: [String] = []
        var start = text.startIndex
        var index = start
        var width = 0
        /// The latest place to break of each kind, best kind first: just past a
        /// space, past a `/` or comma, past a full stop. With the width up to there.
        var stops: [(index: String.Index, width: Int)?] = [nil, nil, nil]

        while index < text.endIndex {
            let character = text[index]
            let characterWidth = character.isASCII ? 1 : 2
            if width + characterWidth > columns, index > start {
                let open = stops.compactMap(\.self).filter { $0.index > start }
                if character != " ", let stop = open.first(where: { $0.width * 2 >= columns }) ?? open.first {
                    pieces.append(String(text[start..<stop.index]))
                    start = stop.index
                    width -= stop.width
                    // Places already passed in the part carried over are still places to break.
                    stops = stops.map { later in
                        later.flatMap { $0.index > stop.index ? ($0.index, $0.width - stop.width) : nil }
                    }
                } else {
                    // The break falls on a space, or there is nowhere better: end the piece here.
                    pieces.append(String(text[start..<index]))
                    start = index
                    width = 0
                    stops = [nil, nil, nil]
                }
                // A piece after the first does not start with the spaces it was broken on.
                while start < text.endIndex, text[start] == " " {
                    start = text.index(after: start)
                }
                if start > index {
                    index = start
                    width = 0
                    stops = [nil, nil, nil]
                }
                continue
            }
            width += characterWidth
            index = text.index(after: index)
            switch character {
            case " ": stops[0] = (index, width)
            case "/", ",": stops[1] = (index, width)
            case ".": stops[2] = (index, width)
            default: break
            }
        }
        if start < text.endIndex || pieces.isEmpty {
            pieces.append(String(text[start...]))
        }
        return pieces
    }
}

/// The lines written on one calendar day, under that day's heading.
nonisolated struct SystemLogDay: Identifiable, Hashable, Sendable {
    /// The position of its first line.
    let id: Int
    /// `2026-11-30`. Nil for lines that carry no date at all.
    let day: String?
    var lines: [SystemLogLine]
}

/// The most recent lines of one log, parsed.
nonisolated struct SystemLogTail: Hashable, Sendable {
    let file: LogFile
    /// Oldest first, grouped by the day they were written.
    let days: [SystemLogDay]
    let lineCount: Int
    /// True when at least one line starts with a time, so the times can have a column of their own.
    let hasTimes: Bool
    /// False for logs that never say INFO or ERROR, where a level filter cannot do anything.
    let marksLevels: Bool

    /// A row longer than this is cut on screen. A single line can run to thousands
    /// of characters; wrapped in full it would push every line around it out of sight.
    static let longestShownLine = 400

    var isEmpty: Bool { lineCount == 0 }

    init(file: LogFile, raw: [String]) {
        var days: [SystemLogDay] = []
        var currentDay: Substring?
        var carried: SystemLogLevel?
        var sawLevel = false
        var sawTime = false

        for (index, rawLine) in raw.enumerated() {
            var text = rawLine
            while let last = text.last, last.isNewline { text.removeLast() }
            if text.contains("\t") { text = text.replacingOccurrences(of: "\t", with: "    ") }

            let stamp = Self.timestampLength(text)
            var level = carried
            var body = text
            var stampLength = 0
            if stamp > 0 {
                sawTime = true
                level = Self.level(in: text, after: stamp)
                carried = level
                if level != nil { sawLevel = true }
                // `2026-11-30 10:01:52,930 INFO …` is drawn as `10:01:52 INFO …`.
                let day = text.prefix(10)
                let time = text.dropFirst(11).prefix(8)
                body = String(time) + text.dropFirst(stamp)
                stampLength = 8
                if day != currentDay || days.isEmpty {
                    currentDay = day
                    days.append(SystemLogDay(id: index, day: String(day), lines: []))
                }
            } else if days.isEmpty {
                days.append(SystemLogDay(id: index, day: nil, lines: []))
            }

            let count = body.count
            let isLong = count > Self.longestShownLine
            let line = SystemLogLine(
                id: index, text: text,
                shown: isLong ? String(body.prefix(Self.longestShownLine)) : body,
                hiddenCount: isLong ? count - Self.longestShownLine : 0,
                stampLength: stampLength, level: level)
            days[days.count - 1].lines.append(line)
        }

        self.file = file
        self.days = days
        lineCount = raw.count
        hasTimes = sawTime
        marksLevels = sawLevel
    }

    /// Everything, for the clipboard: the original lines, oldest first.
    var text: String {
        days.flatMap(\.lines).map(\.text).joined(separator: "\n")
    }

    /// `2026-11-30` → "Monday, November 30", or "Mon, Nov 30" when `abbreviated`
    /// (with the year when it isn't this one).
    static func dayTitle(_ day: String, abbreviated: Bool = false, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = SystemUsageMath.localDay(day, calendar: calendar) else { return day }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let format = abbreviated
            ? Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            : Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        return date.formatted(sameYear ? format : format.year())
    }

    /// The length of a leading `2026-11-30 10:01:52,930` (or `…T10:01:52`), else 0.
    static func timestampLength(_ text: String) -> Int {
        let bytes = Array(text.utf8.prefix(23))
        guard bytes.count >= 19 else { return 0 }
        func digits(_ range: ClosedRange<Int>) -> Bool {
            range.allSatisfy { bytes[$0] >= UInt8(ascii: "0") && bytes[$0] <= UInt8(ascii: "9") }
        }
        guard digits(0...3), bytes[4] == UInt8(ascii: "-"), digits(5...6), bytes[7] == UInt8(ascii: "-"), digits(8...9),
              bytes[10] == UInt8(ascii: " ") || bytes[10] == UInt8(ascii: "T"),
              digits(11...12), bytes[13] == UInt8(ascii: ":"), digits(14...15), bytes[16] == UInt8(ascii: ":"), digits(17...18)
        else { return 0 }
        if bytes.count == 23, bytes[19] == UInt8(ascii: ",") || bytes[19] == UInt8(ascii: "."), digits(20...22) { return 23 }
        return 19
    }

    /// The level word among the first few words after the timestamp
    /// (`… INFO gateway.run: …`, `… ERROR [session] tools.terminal: …`).
    static func level(in text: String, after stamp: Int) -> SystemLogLevel? {
        let head = text.dropFirst(stamp).prefix(48)
        for word in head.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).prefix(3) {
            if let level = SystemLogLevel(word: word) { return level }
        }
        return nil
    }
}
