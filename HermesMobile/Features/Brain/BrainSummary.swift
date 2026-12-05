import Foundation

/// The sentence that opens the Brain tab: what Hermes knows, in words and numbers.
///
///     Hermes knows 12 things about you and keeps 22 notes of its own.
///     It has 86 skills and taught itself 15 of them.
///
/// Only counts that are actually loaded are stated; a part that is not known
/// yet is left out rather than guessed.
nonisolated struct BrainSummary: Hashable, Sendable {
    struct Part: Hashable, Sendable {
        var text: String
        /// The counted phrases carry the emphasis; the words around them are quieter.
        var isStrong = false
    }

    var parts: [Part]

    /// The sentence as plain text, for VoiceOver.
    var plain: String { parts.map(\.text).joined() }

    init(agentName: String, facts: Int, notes: Int, skills: Int?, selfTaught: Int?) {
        var parts: [Part] = []
        func quiet(_ text: String) { parts.append(Part(text: text)) }
        func strong(_ text: String) { parts.append(Part(text: text, isStrong: true)) }

        let things = BrainNaming.counted(facts, "thing", "things")
        let ownNotes = BrainNaming.counted(notes, "note", "notes")
        switch (facts > 0, notes > 0) {
        case (true, true):
            quiet("\(agentName) knows "); strong(things); quiet(" about you and keeps "); strong(ownNotes); quiet(" of its own.")
        case (true, false):
            quiet("\(agentName) knows "); strong(things); quiet(" about you.")
        case (false, true):
            quiet("\(agentName) hasn’t learned anything about you yet, but keeps "); strong(ownNotes); quiet(" of its own.")
        case (false, false):
            quiet("\(agentName) hasn’t learned anything about you yet.")
        }

        if let skills {
            if skills == 0 {
                quiet(" It has no skills yet.")
            } else {
                quiet(" It has "); strong(BrainNaming.counted(skills, "skill", "skills"))
                switch selfTaught {
                case nil:
                    quiet(".")
                case 0?:
                    quiet(skills == 1 ? ", which it didn’t write itself." : " and hasn’t taught itself any yet.")
                case let taught? where taught >= skills:
                    quiet(skills == 1 ? ", which it " : " and "); strong(skills == 1 ? "taught itself" : "taught itself all of them"); quiet(".")
                case let taught?:
                    quiet(" and taught itself "); strong(taught.formatted()); quiet(" of them.")
                }
            }
        }
        self.parts = parts
    }
}
