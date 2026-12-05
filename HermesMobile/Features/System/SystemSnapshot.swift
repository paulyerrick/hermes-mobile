import Foundation
import HermesKit

/// Everything the System tab's first screen shows, fetched together.
///
/// Only the status is required: if the Mac answers that, the screen has a verdict.
/// The other parts are best effort and keep their last value when a refresh misses one.
nonisolated struct SystemSnapshot: Sendable, Hashable {
    var status: SystemStatus
    /// The Mac's own numbers: memory, disk, load.
    var machine: SystemStats?
    var model: ModelInfo?
    var update: UpdateCheck?
    /// The last seven days of usage: the Usage row's one-line summary, and the
    /// totals and chart the detail column opens on when the tab shows two columns.
    var weekReport: UsageReport?
    /// When the Mac's numbers were last asked for.
    var machineCheckedAt: Date?
    /// When the slow-moving parts (model, update, week) were last asked for.
    var detailsCheckedAt: Date?

    /// Totals for the last seven days.
    var week: UsageTotals? { weekReport?.totals }

    /// Hermes can report a change every few seconds while it is busy, and each
    /// report reloads the status. The Mac's memory and disk don't need that pace,
    /// so they are only asked for again once they are this old.
    static let machineLifetime: TimeInterval = 25
    /// The model, the update check and the week's totals change rarely, so the
    /// 30-second refresh leaves them alone until they are this old.
    static let detailsLifetime: TimeInterval = 300
    /// How soon to ask again for a slow-moving part that failed to load.
    static let retryDelay: TimeInterval = 30

    /// One answer from the Mac. The requests run side by side and arrive in any order.
    private enum Part: Sendable {
        case status(SystemStatus)
        case machine(SystemStats?)
        case model(ModelInfo?)
        case update(UpdateCheck?)
        case week(UsageReport?)
    }

    /// Reads a fresh snapshot. Throws only when the status itself can't be read.
    ///
    /// - Parameters:
    ///   - previous: what is on screen now; fills in any optional part that fails this time.
    ///   - refreshEverything: ask again for every part even if it is recent
    ///     (a pull to refresh, or trying again after a failure).
    static func load(from client: HermesClient, previous: SystemSnapshot?, refreshEverything: Bool) async throws -> SystemSnapshot {
        func isStale(_ checkedAt: Date?, after lifetime: TimeInterval) -> Bool {
            checkedAt.map { Date().timeIntervalSince($0) > lifetime } ?? true
        }
        let wantsMachine = refreshEverything || isStale(previous?.machineCheckedAt, after: machineLifetime)
        let wantsDetails = refreshEverything || isStale(previous?.detailsCheckedAt, after: detailsLifetime)

        // A task group rather than `async let`: optional `async let`s crashed the
        // concurrency runtime here ("freed pointer was not the last allocation").
        return try await withThrowingTaskGroup(of: Part.self) { group in
            group.addTask { .status(try await client.status()) }
            if wantsMachine {
                group.addTask { .machine(try? await client.systemStats()) }
            }
            if wantsDetails {
                group.addTask { .model(try? await client.modelInfo()) }
                group.addTask { .update(try? await client.updateCheck()) }
                group.addTask { .week(try? await client.usage(days: 7)) }
            }

            var status: SystemStatus?
            var machine = previous?.machine
            var model = previous?.model
            var update = previous?.update
            var week = previous?.weekReport
            var gotMachine = false
            var missedADetail = false
            for try await part in group {
                switch part {
                case .status(let value):
                    status = value
                case .machine(let value):
                    machine = value ?? machine
                    gotMachine = value != nil
                case .model(let value):
                    model = value ?? model
                    missedADetail = missedADetail || value == nil
                case .update(let value):
                    update = value ?? update
                    missedADetail = missedADetail || value == nil
                case .week(let value):
                    week = value ?? week
                    missedADetail = missedADetail || value == nil
                }
            }
            guard let status else { throw HermesError.notConnected }

            // A part that didn't answer is asked for again soon, not after its full lifetime.
            let now = Date()
            let detailsCheckedAt = !wantsDetails
                ? previous?.detailsCheckedAt
                : (missedADetail ? now.addingTimeInterval(retryDelay - detailsLifetime) : now)
            return SystemSnapshot(
                status: status, machine: machine, model: model, update: update, weekReport: week,
                machineCheckedAt: gotMachine ? now : previous?.machineCheckedAt,
                detailsCheckedAt: detailsCheckedAt)
        }
    }
}
