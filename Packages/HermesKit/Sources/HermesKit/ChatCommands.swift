import Foundation

/// One suggestion in the `/` menu, as `complete.slash` offers it.
public struct SlashSuggestion: Sendable, Hashable, Identifiable {
    public var id: String { insertion }
    /// What the composer holds once this is picked (`/model`, `/personality concise`).
    public var insertion: String
    /// The label to show (`/model`, or just the argument at an argument stage).
    public var display: String
    /// One line about it.
    public var meta: String
    /// A skill rather than a built-in command.
    public var isSkill: Bool

    public init(insertion: String, display: String, meta: String = "", isSkill: Bool = false) {
        self.insertion = insertion
        self.display = display
        self.meta = meta
        self.isSkill = isSkill
    }

    /// Reads `complete.slash`'s answer for `text`. Argument completions carry only
    /// the argument, so they are joined to the part of `text` before `replace_from`.
    public static func parse(_ result: JSONValue, typed text: String) -> [SlashSuggestion] {
        let replaceFrom = result["replace_from"].intValue ?? 1
        let isArgument = replaceFrom > 1
        let prefix = isArgument ? String(text.prefix(replaceFrom)) : ""
        var seen = Set<String>()
        return (result["items"].arrayValue ?? []).compactMap { item in
            guard let raw = item["text"].stringValue?.nonEmpty else { return nil }
            let insertion = isArgument ? prefix + raw : (raw.hasPrefix("/") ? raw : "/" + raw)
            guard seen.insert(insertion).inserted else { return nil }
            return SlashSuggestion(
                insertion: insertion,
                display: item["display"].stringValue?.nonEmpty ?? raw,
                meta: item["meta"].stringValue ?? "",
                isSkill: item["kind"].stringValue == "skill")
        }
    }
}

/// A model to switch a thread to.
public struct ModelChoice: Sendable, Hashable {
    public var provider: String
    public var model: String

    public init(provider: String, model: String) {
        self.provider = provider
        self.model = model
    }

    /// The value `config.set model` takes. `--session` keeps the pick to this thread,
    /// so choosing a model on the phone never rewrites the bot's default.
    var configValue: String { "\(model) --provider \(provider) --session" }
}

/// What came of asking to switch models.
public enum ModelSwitchOutcome: Sendable, Hashable {
    /// The thread runs on the new model now.
    case switched(String)
    /// A turn is running; the switch lands when the next one starts.
    case deferred(String)
    /// Hermes wants a yes first (an expensive model, say). Ask with this text,
    /// then call again with `confirmed: true`.
    case needsConfirmation(String)
}

/// What a `/` command left for the composer.
public enum ChatCommandOutcome: Sendable, Hashable {
    case done
    /// Text to put back in the composer for editing (`/undo`).
    case prefill(String)
    /// A bare `/model`: show the model picker.
    case showModelPicker
}

extension String {
    /// `/name arg…` split into the command's name (lowercased, without the slash) and its argument.
    var slashParts: (name: String, arg: String) {
        let body = drop { $0 == "/" }
        let pieces = body.split(maxSplits: 1, omittingEmptySubsequences: true) { $0 == " " || $0 == "\n" }
        let name = pieces.first.map { String($0).lowercased() } ?? ""
        let arg = pieces.count > 1 ? String(pieces[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (name, arg)
    }
}

// MARK: - ChatSession

extension ChatSession {
    /// The models this thread can switch to, as Hermes Desktop's model menu lists them.
    public func modelCatalog(refresh: Bool = false) async throws -> BotModelCatalog {
        var params: [String: JSONValue] = ["explicit_only": false, "include_unconfigured": false]
        if let runtimeSessionID { params["session_id"] = .string(runtimeSessionID) }
        if let profile { params["profile"] = .string(profile) }
        if refresh { params["refresh"] = true }
        return try await gateway.call("model.options", .object(params), timeout: refresh ? 90 : 45).decode(BotModelCatalog.self)
    }

    /// Switches this thread to another model. A new thread is set up on the Mac first,
    /// since a model belongs to a live session.
    public func switchModel(to choice: ModelChoice, confirmed: Bool = false) async throws -> ModelSwitchOutcome {
        let runtime = try await liveSession()
        var params: [String: JSONValue] = [
            "session_id": .string(runtime), "key": "model", "value": .string(choice.configValue),
        ]
        if confirmed { params["confirm_expensive_model"] = true }
        let result = try await gateway.call("config.set", .object(params), timeout: 60)
        if result["confirm_required"].boolValue == true {
            let message = result["confirm_message"].stringValue?.nonEmpty ?? result["warning"].stringValue?.nonEmpty
            return .needsConfirmation(message ?? "\(choice.model) costs more than usual to run. Switch anyway?")
        }
        if result["deferred"].boolValue == true || result["status"].stringValue == "deferred" {
            return .deferred(choice.model)
        }
        noteModel(choice.model)
        return .switched(choice.model)
    }

    /// The `/` menu for what is typed so far. Asks nothing of a thread that is not live yet.
    public func slashSuggestions(for text: String) async throws -> [SlashSuggestion] {
        guard text.hasPrefix("/") else { return [] }
        var params: [String: JSONValue] = ["text": .string(text)]
        if let runtimeSessionID { params["session_id"] = .string(runtimeSessionID) }
        if let profile { params["profile"] = .string(profile) }
        let result = try await gateway.call("complete.slash", .object(params), timeout: 15)
        return SlashSuggestion.parse(result, typed: text)
    }

    /// Runs a `/` command the way Hermes Desktop does: `slash.exec` first, then
    /// `command.dispatch` for the skills and quick commands that one hands off.
    /// What it says lands in the transcript as a notice.
    public func runCommand(_ text: String) async -> ChatCommandOutcome {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard command.hasPrefix("/") else {
            await send(command)
            return .done
        }
        if keepsOneConversation, case .compact = BotChatCommand.interpret(command) {
            await send(command)  // a Bot Chat compacts instead of resetting
            return .done
        }
        let (name, arg) = command.slashParts
        guard !name.isEmpty else { return .done }
        if name == "model", arg.isEmpty { return .showModelPicker }
        return await perform(command: command, name: name, arg: arg, aliasDepth: 0)
    }

    private func perform(command: String, name: String, arg: String, aliasDepth: Int) async -> ChatCommandOutcome {
        beginCommand()
        defer { endCommand() }
        do {
            let runtime = try await liveSession()
            let result: JSONValue
            do {
                let body = String(command.drop { $0 == "/" })
                result = try await gateway.call("slash.exec", ["command": .string(body), "session_id": .string(runtime)], timeout: 180)
            } catch let error as HermesError where Self.isHandedOff(error) {
                result = try await gateway.call(
                    "command.dispatch", ["name": .string(name), "arg": .string(arg), "session_id": .string(runtime)], timeout: 180)
            }
            return await handle(result, command: command, arg: arg, aliasDepth: aliasDepth)
        } catch {
            let error = HermesError.wrap(error)
            addNotice("\(command)\n\(error.errorDescription ?? "That command didn’t run.")", style: .warning)
            return .done
        }
    }

    private func handle(_ result: JSONValue, command: String, arg: String, aliasDepth: Int) async -> ChatCommandOutcome {
        let notice = result["notice"].stringValue?.nonEmpty
        switch result["type"].stringValue {
        case "alias":
            guard let target = result["target"].stringValue?.nonEmpty, aliasDepth < 3 else { break }
            let next = "/" + target.drop { $0 == "/" } + (arg.isEmpty ? "" : " " + arg)
            let parts = next.slashParts
            return await perform(command: next, name: parts.name, arg: parts.arg, aliasDepth: aliasDepth + 1)
        case "send", "skill":
            if let notice { addNotice(notice) }
            guard let message = result["message"].stringValue?.nonEmpty else {
                addNotice("\(command): nothing to send.", style: .warning)
                return .done
            }
            await send(message, shownAs: result["display"].stringValue?.nonEmpty ?? command)
            return .done
        case "prefill":
            if let notice { addNotice(notice) }
            if let message = result["message"].stringValue?.nonEmpty { return .prefill(message) }
            return .done
        default:
            break
        }
        var output = result["output"].stringValue?.nonEmpty ?? "Done."
        if let warning = result["warning"].stringValue?.nonEmpty { output = "\(warning)\n\(output)" }
        addNotice("\(command)\n\(output)")
        return .done
    }

    /// Codes for "slash.exec does not run this one; command.dispatch does".
    private static func isHandedOff(_ error: HermesError) -> Bool {
        guard case .rpc(let code, _) = error else { return false }
        return code == 4018
    }
}
