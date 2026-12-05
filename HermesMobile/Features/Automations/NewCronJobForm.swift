import Foundation
import HermesKit
import Observation

/// The common schedules the new-job form offers, plus a raw expression.
nonisolated enum CronSchedulePreset: String, CaseIterable, Identifiable, Sendable {
    case everyDay, weekdays, weekly, advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .everyDay: "Every day"
        case .weekdays: "Weekdays"
        case .weekly: "Weekly"
        case .advanced: "Advanced"
        }
    }

    /// The cron expression for a preset at a time of day. `weekday` is cron's: 0 is Sunday.
    func expression(hour: Int, minute: Int, weekday: Int) -> String? {
        switch self {
        case .everyDay: "\(minute) \(hour) * * *"
        case .weekdays: "\(minute) \(hour) * * 1-5"
        case .weekly: "\(minute) \(hour) * * \(weekday)"
        case .advanced: nil
        }
    }

    /// Days for the weekly picker, Monday first, with cron's numbers.
    static let weekdayChoices: [(number: Int, name: String)] = [
        (1, "Monday"), (2, "Tuesday"), (3, "Wednesday"), (4, "Thursday"), (5, "Friday"), (6, "Saturday"), (0, "Sunday"),
    ]
}

/// A place a new job can deliver to, as the Mac lists them.
nonisolated struct CronDeliveryOption: Hashable, Sendable, Identifiable {
    /// The value Hermes stores: `local`, `telegram`, `sendblue`, …
    let id: String
    let title: String
    let symbol: String
    /// False when the channel has no home chat to deliver to yet.
    var isReady = true

    /// Always available: results are saved on the Mac and sent nowhere.
    static let local = CronDeliveryOption(id: "local")

    init(id: String, serverName: String? = nil, isReady: Bool = true) {
        let delivery = AutomationsDelivery(deliver: id)
        self.id = id
        self.symbol = delivery.symbol
        self.isReady = isReady
        if id == "local" {
            title = "Keep on the Mac"
        } else if case .unknown = ThreadSource(id) {
            // A channel this app has no name of its own for, or one chat of several: use the Mac's name.
            title = serverName ?? delivery.title
        } else {
            title = delivery.title
        }
    }

    /// Reads `GET /api/cron/delivery-targets`: `{"targets": [{"id", "name", "home_target_set"}]}`.
    static func options(from response: JSONValue) -> [CronDeliveryOption] {
        let listed = (response["targets"].arrayValue ?? []).compactMap { target -> CronDeliveryOption? in
            guard let id = target["id"].stringValue, !id.isEmpty else { return nil }
            return CronDeliveryOption(
                id: id, serverName: target["name"].stringValue, isReady: target["home_target_set"].boolValue ?? true)
        }
        return listed.contains { $0.id == "local" } ? listed : [.local] + listed
    }
}

/// What the owner has entered for a new scheduled job, and the request it becomes.
@Observable
final class NewCronJobForm {
    var name = ""
    /// What Hermes should do on each run.
    var prompt = ""
    var preset: CronSchedulePreset = .everyDay
    /// The time of day for the presets, on the Mac's clock.
    var hour = 9
    var minute = 0
    /// Cron's day number for the weekly preset: 1 is Monday.
    var weekday = 1
    var advancedExpression = ""
    var deliver = CronDeliveryOption.local.id
    /// Create the job without putting it on its schedule yet.
    var startsPaused = false
    /// The bot that will own the job; nil for the default one.
    var profile: String?

    private(set) var isSaving = false
    /// Why the last attempt to create the job failed, in Hermes's words.
    private(set) var failure: String?

    /// The schedule to send to Hermes.
    var schedule: String {
        preset.expression(hour: hour, minute: minute, weekday: weekday)
            ?? advancedExpression.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The schedule in plain language, when this app can read it.
    var schedulePhrase: String? {
        CronScheduleFormatter.device.phrase(for: schedule)
    }

    /// The preset's time as a `Date` for a time picker. Only the hour and minute mean anything.
    var time: Date {
        get { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            hour = parts.hour ?? hour
            minute = parts.minute ?? minute
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What is still missing before the job can be created; nil when it is ready.
    var missing: String? {
        if trimmedName.isEmpty { return "Give the job a name." }
        if trimmedPrompt.isEmpty { return "Say what Hermes should do." }
        if schedule.isEmpty { return "Enter a schedule." }
        return nil
    }

    var canSave: Bool { missing == nil && !isSaving }

    var draft: CronJobDraft {
        CronJobDraft(name: trimmedName, prompt: trimmedPrompt, schedule: schedule, deliver: deliver, paused: startsPaused)
    }

    /// Creates the job on the Mac. Returns it, or nil with `failure` set.
    func save(into model: AutomationsModel, using client: HermesClient?) async -> CronJob? {
        guard canSave else { return nil }
        isSaving = true
        defer { isSaving = false }
        failure = nil
        do {
            return try await model.create(draft, profile: profile, using: client)
        } catch {
            failure = HermesError.wrap(error).localizedDescription
            return nil
        }
    }

    func clearFailure() {
        failure = nil
    }
}
