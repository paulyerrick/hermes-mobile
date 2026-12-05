import Foundation

/// A coding key for any string, so models can read fields by name without
/// declaring a `CodingKeys` enum per type.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Forgiving field access over a keyed container.
///
/// The Hermes API drifts between endpoints and versions: the session list sends
/// `archived: true` where the detail sends `archived: 1`, timestamps are epoch
/// seconds in one place and ISO strings in another, and new fields appear all
/// the time. Every accessor here returns nil (or a default) instead of throwing,
/// so a model never fails to decode because of one odd field.
struct Fields {
    let container: KeyedDecodingContainer<AnyKey>?

    init(_ decoder: any Decoder) {
        container = try? decoder.container(keyedBy: AnyKey.self)
    }

    func has(_ key: String) -> Bool {
        container?.contains(AnyKey(key)) ?? false
    }

    func json(_ key: String) -> JSONValue {
        guard let container else { return .null }
        return (try? container.decodeIfPresent(JSONValue.self, forKey: AnyKey(key))) ?? .null
    }

    /// A string; numbers and bools are rendered rather than rejected.
    func string(_ key: String) -> String? {
        switch json(key) {
        case .string(let value): value
        case .number(let value):
            value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        case .bool(let value): value ? "true" : "false"
        default: nil
        }
    }

    /// A string that is nil when empty or whitespace.
    func nonEmptyString(_ key: String) -> String? {
        guard let value = string(key), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    func bool(_ key: String) -> Bool? {
        switch json(key) {
        case .bool(let value): value
        case .number(let value): value != 0
        case .string(let value):
            switch value.lowercased() {
            case "true", "1", "yes": true
            case "false", "0", "no", "": false
            default: nil
            }
        default: nil
        }
    }

    func int(_ key: String) -> Int? {
        switch json(key) {
        case .number(let value): value.isFinite ? Int(value) : nil
        case .string(let value): Int(value) ?? Double(value).flatMap { $0.isFinite ? Int($0) : nil }
        case .bool(let value): value ? 1 : 0
        default: nil
        }
    }

    func double(_ key: String) -> Double? {
        switch json(key) {
        case .number(let value): value
        case .string(let value): Double(value)
        default: nil
        }
    }

    /// A date from epoch seconds (int or float), epoch milliseconds, or an ISO 8601 string.
    func date(_ key: String) -> Date? {
        HermesDate.parse(json(key))
    }

    func strings(_ key: String) -> [String] {
        (json(key).arrayValue ?? []).compactMap(\.stringValue)
    }

    /// A nested value of any Decodable type; nil when absent or malformed.
    func value<T: Decodable>(_ key: String, as type: T.Type = T.self) -> T? {
        guard let container else { return nil }
        return (try? container.decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil
    }

    /// An array that keeps every element that decodes and drops the ones that don't.
    func array<T: Decodable>(_ key: String, of type: T.Type = T.self) -> [T] {
        guard let container, let wrapped = try? container.decodeIfPresent([Lossy<T>].self, forKey: AnyKey(key)) else {
            return []
        }
        return wrapped.compactMap(\.value)
    }
}

/// Decodes to nil instead of throwing, so one bad element never sinks an array.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Decodes a top-level array leniently.
struct LossyArray<T: Decodable>: Decodable {
    let values: [T]
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        values = try container.decode([Lossy<T>].self).compactMap(\.value)
    }
}

/// The date formats Hermes uses on the wire.
public enum HermesDate {
    /// Parses epoch seconds, epoch milliseconds or an ISO 8601 string.
    public static func parse(_ value: JSONValue) -> Date? {
        switch value {
        case .number(let number): from(epoch: number)
        case .string(let text): parse(text)
        default: nil
        }
    }

    public static func from(epoch value: Double) -> Date? {
        guard value.isFinite, value > 0 else { return nil }
        // Anything past the year 5138 in seconds is really milliseconds.
        return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
    }

    /// Parses `2026-11-30T09:33:00.123456-07:00`, `…T09:33:00-07:00`, `…T09:33:00Z`,
    /// the same without a zone (read as UTC) and a bare `2026-11-30`.
    public static func parse(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let number = Double(trimmed) { return from(epoch: number) }

        var candidate = trimmed.replacingOccurrences(of: " ", with: "T")
        if candidate.count == 10 { candidate += "T00:00:00Z" }
        if !hasZone(candidate) { candidate += "Z" }

        // ISO8601DateFormatter wants at most millisecond precision; Python sends microseconds.
        let (whole, fraction) = splitFraction(candidate)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: whole) else { return nil }
        return date.addingTimeInterval(fraction)
    }

    private static func hasZone(_ text: String) -> Bool {
        guard let timeStart = text.firstIndex(of: "T") else { return false }
        let time = text[text.index(after: timeStart)...]
        return time.hasSuffix("Z") || time.contains("+") || time.contains("-")
    }

    /// Removes `.123456` from the time, returning the rest and the fraction in seconds.
    private static func splitFraction(_ text: String) -> (String, TimeInterval) {
        guard let dot = text.firstIndex(of: ".") else { return (text, 0) }
        let afterDot = text[text.index(after: dot)...]
        let digits = afterDot.prefix { $0.isNumber }
        guard !digits.isEmpty else { return (text, 0) }
        let rest = afterDot.dropFirst(digits.count)
        let fraction = Double("0." + digits) ?? 0
        return (String(text[..<dot]) + rest, fraction)
    }
}

/// Builds any HermesKit model from JSON text, for SwiftUI previews and tests:
///
///     let job = try HermesJSON.decode(CronJob.self, from: #"{"id": "j1", "name": "Morning brief", "state": "paused"}"#)
public enum HermesJSON {
    public static func decode<T: Decodable>(_ type: T.Type = T.self, from json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}

extension String {
    /// nil when empty or only whitespace.
    var nonEmpty: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
