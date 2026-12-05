import Foundation

/// A picture or file that went with a message, as the transcript shows it.
public struct MessageAttachment: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// A picture Hermes looks at.
        case image
        /// Any other file, handed to Hermes as a file in its workspace.
        case file
    }

    public var kind: Kind
    /// The file name, as the owner would recognise it.
    public var name: String
    /// A small JPEG of a picture sent from this phone. Nil for ones read back from the Mac.
    public var preview: Data?

    public init(kind: Kind, name: String, preview: Data? = nil) {
        self.kind = kind
        self.name = name
        self.preview = preview
    }
}

/// A picture or file to send with a message, already in a form Hermes accepts.
public struct OutgoingAttachment: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var kind: MessageAttachment.Kind
    /// A file name with an extension; Hermes uses the extension to tell what the file is.
    public var name: String
    /// The bytes' media type, such as `image/png` or `application/pdf`.
    public var mimeType: String
    public var data: Data
    /// A small JPEG for the composer and the sent bubble.
    public var preview: Data?

    public init(id: UUID = UUID(), kind: MessageAttachment.Kind, name: String, mimeType: String, data: Data, preview: Data? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.mimeType = mimeType
        self.data = data
        self.preview = preview
    }

    /// Hermes refuses a picture over 25 MB; files are held to the same so a send over
    /// Tailscale stays reasonable.
    public static let maxBytes = 25 * 1024 * 1024

    /// The extensions Hermes takes as pictures. Anything else is sent as a file.
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp"]

    var dataURL: String { "data:\(mimeType);base64,\(data.base64EncodedString())" }

    var shown: MessageAttachment { MessageAttachment(kind: kind, name: name, preview: preview) }
}

/// Reads the attachment markers Hermes leaves in a stored message
/// (`[Image attached at: …]`, `@file:…` and the like) out of its text.
enum AttachmentMarkers {
    /// The text with the marker lines taken out, and what they named.
    static func split(_ text: String) -> (text: String, attachments: [MessageAttachment]) {
        var kept: [Substring] = []
        var found: [MessageAttachment] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let attachment = attachment(in: line.trimmingCharacters(in: .whitespaces)) {
                found.append(attachment)
            } else {
                kept.append(line)
            }
        }
        guard !found.isEmpty else { return (text, []) }
        let rest = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (rest, found)
    }

    private static let bracketed: [(prefix: String, kind: MessageAttachment.Kind)] = [
        ("[Image attached at: ", .image),
        ("[Image attached: ", .image),
        ("[User attached image: ", .image),
        ("[User attached PDF: ", .file),
        ("[User attached file: ", .file),
    ]

    private static func attachment(in line: String) -> MessageAttachment? {
        for (prefix, kind) in bracketed where line.hasPrefix(prefix) && line.hasSuffix("]") {
            var value = String(line.dropFirst(prefix.count).dropLast())
            if prefix == "[User attached PDF: ", let pages = value.range(of: " (", options: .backwards) {
                value = String(value[..<pages.lowerBound])
            }
            return MessageAttachment(kind: kind, name: displayName(value))
        }
        if line.hasPrefix("@file:"), !line.dropFirst(6).isEmpty {
            var value = String(line.dropFirst(6))
            // A quoted ref (`@file:"a b.pdf"`) is one value; a bare one ends at the first space.
            if value.hasPrefix("\""), let end = value.dropFirst().firstIndex(of: "\"") {
                value = String(value[value.index(after: value.startIndex)..<end])
            } else if value.contains(" ") {
                return nil
            }
            return MessageAttachment(kind: .file, name: displayName(value))
        }
        return nil
    }

    private static func displayName(_ value: String) -> String {
        let name = (value as NSString).lastPathComponent
        return name.isEmpty ? value : name
    }
}
