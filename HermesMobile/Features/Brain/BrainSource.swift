import Foundation
import HermesKit

/// Everything the Brain tab asks of the Mac, as plain functions.
///
/// The screens talk to this rather than to `HermesClient` directly so that
/// previews and the DEBUG sample routes can run the same screens on made-up
/// data, with no network and no risk to the owner's real memories.
nonisolated struct BrainSource: Sendable {
    var graph: @Sendable () async throws -> LearningGraph
    var skills: @Sendable () async throws -> [Skill]
    var servers: @Sendable () async throws -> [MCPServer]
    var memorySummary: @Sendable () async throws -> MemorySummary
    /// The whole text of one memory (the graph cuts long ones short).
    var memoryText: @Sendable (_ nodeID: String) async throws -> String
    /// A skill's file: settings block and instructions.
    var skillFile: @Sendable (_ name: String) async throws -> String
    var editMemory: @Sendable (_ nodeID: String, _ text: String) async throws -> Void
    var forgetMemory: @Sendable (_ nodeID: String) async throws -> Void
    var setSkillEnabled: @Sendable (_ name: String, _ enabled: Bool) async throws -> Void
    var setServerEnabled: @Sendable (_ name: String, _ enabled: Bool) async throws -> Void
    /// True for made-up data. Only then may a DEBUG route carry an action through.
    var isSample = false
    /// What the agent is called in this data, when the data says. Made-up data that is
    /// shown to other people brings a name of its own; nil leaves it to the paired Mac.
    var agentName: String?
}

nonisolated extension BrainSource {
    /// The owner's real Hermes.
    static func live(_ client: HermesClient) -> BrainSource {
        BrainSource(
            graph: { try await client.learningGraph() },
            skills: { try await client.skills() },
            servers: { try await client.mcpServers() },
            memorySummary: { try await client.memorySummary() },
            memoryText: { try await client.learningNode(id: $0).content },
            skillFile: { try await client.skillContent(name: $0).content },
            editMemory: { try confirm(await client.editLearningNode(id: $0, content: $1)) },
            forgetMemory: { try confirm(await client.deleteLearningNode(id: $0)) },
            setSkillEnabled: { try confirm(await client.setSkillEnabled(name: $0, enabled: $1)) },
            setServerEnabled: { try confirm(await client.setMCPServerEnabled(name: $0, enabled: $1)) }
        )
    }

    /// Hermes can answer 200 with `ok: false` and the reason; treat that as the refusal it is.
    private static func confirm(_ answer: Acknowledgement) throws {
        guard !answer.ok else { return }
        throw HermesError.rpc(code: 0, message: answer.body["message"].stringValue ?? answer.body["error"].stringValue ?? "")
    }
}

/// What the Connections screen shows.
nonisolated struct BrainConnections: Sendable, Hashable {
    var servers: [MCPServer]
    /// Nil when only this part failed to load; the connections are still worth showing.
    var memory: MemorySummary?
}

/// How Hermes reaches one outside tool, in words that are safe to show.
///
/// A connection's address and command line can carry keys (in the path, the
/// query or the arguments), so only the address's host or the command's name
/// is ever shown.
nonisolated struct BrainConnectionRoute: Hashable, Sendable {
    /// "Web address", "Local command" or "Connection".
    var kind: String
    /// The host or the command's name, when there is one.
    var target: String?

    init(_ server: MCPServer) {
        if let url = server.url?.trimmingCharacters(in: .whitespaces), !url.isEmpty {
            kind = "Web address"
            target = Self.host(of: url)
        } else if let command = server.command?.trimmingCharacters(in: .whitespaces), !command.isEmpty {
            kind = "Local command"
            target = Self.commandName(command)
        } else {
            switch server.transport {
            case "http", "sse": kind = "Web address"
            case "stdio": kind = "Local command"
            default: kind = "Connection"
            }
            target = nil
        }
    }

    private static func host(of address: String) -> String? {
        let withScheme = address.contains("://") ? address : "https://" + address
        guard let host = URLComponents(string: withScheme)?.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The program's name: no folder, no arguments, no `KEY=value` prefix.
    private static func commandName(_ command: String) -> String? {
        let program = command.split(whereSeparator: \.isWhitespace).first { !$0.contains("=") } ?? ""
        let name = program.split(separator: "/").last.map(String.init) ?? ""
        return name.isEmpty ? nil : name
    }

    /// How the connection signs in, when Hermes says.
    static func signIn(_ auth: String?) -> String? {
        switch auth {
        case "oauth": "Browser sign-in"
        case "header": "Access key"
        default: nil
        }
    }

    /// A file size for a person: "2 KB", or "Empty".
    static func fileSize(_ bytes: Int) -> String {
        bytes <= 0 ? "Empty" : Int64(bytes).formatted(.byteCount(style: .file))
    }
}
