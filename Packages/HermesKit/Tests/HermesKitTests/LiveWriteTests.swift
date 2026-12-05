import Foundation
import Testing

@testable import HermesKit

/// The few writes the live suite makes. Each one cleans up after itself:
/// the thread it creates is deleted, and so is the scheduled job.
@MainActor
@Suite(.enabled(if: Live.isEnabled), .serialized)
struct LiveWriteTests {
    @Test func aFullTurnThenRenamePinArchiveDelete() async throws {
        let client = Live.client
        let socket = GatewaySocket(connection: Live.connection, baseURL: Live.baseURL!)
        try await socket.connect()

        let chat = ChatSession(client: client, transport: socket, storedSessionID: nil)
        await chat.send("Connection test. Reply with exactly one word: pong")
        let storedID = try #require(chat.storedSessionID, "session.create returns the stored id")
        var failures: [String] = []

        // From here on the thread exists, so every path below ends by deleting it.
        do {
            await eventually("the reply", timeout: .seconds(150)) {
                switch chat.phase {
                case .idle, .failed: true
                default: false
                }
            }
            #expect(chat.phase == .idle)
            let reply = chat.items.last { $0.assistantMessage != nil }?.assistantMessage
            #expect(reply?.text.lowercased().contains("pong") == true)
            #expect(reply?.isStreaming == false)
            #expect(chat.items.first?.userMessage?.delivery == .sent)
            #expect(chat.usage != nil)
            #expect(chat.model != nil)

            // The same thread read back cold from the stored transcript.
            let reread = ChatSession(client: client, transport: socket, storedSessionID: storedID)
            await reread.load()
            #expect(reread.phase == .idle)
            #expect(reread.items.first?.userMessage?.text.hasPrefix("Connection test.") == true)
            #expect(reread.items.contains { $0.assistantMessage?.text.lowercased().contains("pong") == true })

            // Release the live session, then edit the stored thread.
            await chat.detach()
            // Titles are unique across threads, so each run gets its own.
            let title = "\(Live.testSessionTitle) \(UUID().uuidString.prefix(6))"
            try await client.updateSession(id: storedID, changes: SessionChanges(title: title))
            #expect(try await client.session(id: storedID).title == title)

            try await client.updateSession(id: storedID, changes: SessionChanges(pinned: true))
            #expect(try await client.session(id: storedID).pinned)
            try await client.updateSession(id: storedID, changes: SessionChanges(archived: true, pinned: false))
            let archived = try await client.session(id: storedID)
            #expect(archived.archived)
            #expect(archived.pinned == false)

            let archivedPage = try await client.sessions(SessionQuery(limit: 50, archived: .only, minMessages: 0))
            #expect(archivedPage.sessions.contains { $0.id == storedID })
        } catch {
            failures.append("\(error)")
        }

        await chat.detach()
        try await client.deleteSession(id: storedID)
        do {
            _ = try await client.session(id: storedID)
            Issue.record("the test thread should be gone")
        } catch let error as HermesError {
            #expect(error == .http(status: 404, message: "Session not found") || { if case .http(404, _) = error { true } else { false } }())
        }
        // Deleting what is already gone is a success, not an error.
        try await client.deleteSession(id: storedID)

        await socket.disconnect()
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test func aScheduledJobCanBeCreatedPausedResumedAndDeleted() async throws {
        let client = Live.client
        let draft = CronJobDraft(
            name: Live.testCronName, prompt: "Reply with the single word: ok", schedule: "0 9 1 2 *", deliver: "local", paused: true)
        let job = try await client.createCronJob(draft)
        var failures: [String] = []
        do {
            #expect(job.name == Live.testCronName)
            #expect(job.isPaused)
            #expect(job.state == "paused")
            #expect(job.scheduleExpression == "0 9 1 2 *")

            let fetched = try await client.cronJob(id: job.id, profile: job.profile)
            #expect(fetched.id == job.id)
            #expect(try await client.cronJobs().contains { $0.id == job.id })

            let resumed = try await client.resumeCronJob(id: job.id, profile: job.profile)
            #expect(resumed.isPaused == false)
            #expect(resumed.state == "scheduled")
            let next = try #require(resumed.nextRunAt)
            #expect(next.timeIntervalSinceNow > 24 * 3600, "a once-a-year schedule is not about to fire")

            let paused = try await client.pauseCronJob(id: job.id, profile: job.profile)
            #expect(paused.isPaused)

            let renamed = try await client.updateCronJob(id: job.id, profile: job.profile, updates: ["name": .string(Live.testCronName)])
            #expect(renamed.name == Live.testCronName)
        } catch {
            failures.append("\(error)")
        }
        try await client.deleteCronJob(id: job.id, profile: job.profile)
        #expect(try await client.cronJobs().contains { $0.id == job.id } == false)
        #expect(failures.isEmpty, "\(failures)")
    }
}
