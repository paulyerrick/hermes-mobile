import HermesKit
import SwiftUI

/// Something the owner can do to a scheduled job that asks first.
///
/// The list's swipe actions and the job's own screen both go through this, so the
/// question is worded the same wherever it is asked.
nonisolated enum CronJobAction: Hashable, Sendable {
    case pause(CronJob)
    case resume(CronJob)
    case runNow(CronJob)
    case delete(CronJob)

    var job: CronJob {
        switch self {
        case .pause(let job), .resume(let job), .runNow(let job), .delete(let job): job
        }
    }

    /// Pause for a job that is scheduled, resume for one that is paused.
    static func toggle(_ job: CronJob) -> CronJobAction {
        job.isPaused ? .resume(job) : .pause(job)
    }

    var title: String {
        let name = "“\(job.displayName)”"
        return switch self {
        case .pause: "Pause \(name)?"
        case .resume: "Resume \(name)?"
        case .runNow: "Run \(name) now?"
        case .delete: "Delete \(name)?"
        }
    }

    /// What will happen, in full.
    func message(now: Date = .now) -> String {
        switch self {
        case .pause(let job):
            var text = "It won’t run again until you resume it."
            if let next = job.nextRunAt, next > now {
                text += " Its next run would have been \(Self.midSentence(AutomationsTimeFormat.absoluteWithDay(next, now: now)))."
            }
            return text

        case .resume(let job):
            var text = "It goes back on its schedule (\(Self.midSentence(job.schedulePhrase()))) and will \(job.delivery.sentence)."
            // Hermes keeps the slot a job was paused across and may run it once on resume.
            if let missed = job.nextRunAt, missed < now {
                text += " Hermes may run it once right away to catch up on the run it missed while paused."
            }
            return text

        case .runNow(let job):
            var text = "It will run on the Mac immediately and \(job.delivery.sentence)."
            if job.isPaused { text += " Running a paused job also resumes its schedule." }
            return text

        case .delete:
            return "This removes the schedule, its instructions and the output saved on the Mac. A run in progress is stopped. It can’t be undone."
        }
    }

    /// The button that goes ahead: says what happens.
    var confirmLabel: String {
        switch self {
        case .pause: "Pause schedule"
        case .resume: "Resume schedule"
        case .runNow: "Run now"
        case .delete: "Delete job"
        }
    }

    var isDestructive: Bool {
        if case .delete = self { true } else { false }
    }

    /// "Today at 4:00 PM" reads as "today at 4:00 PM" inside a sentence, and "Every day at…" as
    /// "every day at…"; a weekday or a month keeps its capital.
    private static func midSentence(_ phrase: String) -> String {
        for word in ["Today", "Tomorrow", "Yesterday", "Every", "The", "Weekdays", "Weekends", "Once"] where phrase.hasPrefix(word) {
            return word.lowercased() + phrase.dropFirst(word.count)
        }
        return phrase
    }
}

extension View {
    /// Asks about the model's pending action from this screen, while `asksHere` is true.
    ///
    /// The question is kept in the model, so it does not matter which screen it was
    /// asked from, but an alert only appears from a screen that is on show, and in one
    /// stack the list is covered by the open job's screen. So the open job's screen asks
    /// whenever there is one and the list asks otherwise: exactly one of them, in either layout.
    func cronJobConfirmation(from model: AutomationsModel, asksHere: Bool, using client: HermesClient?) -> some View {
        cronJobConfirmation(
            Binding(
                get: { asksHere ? model.pendingAction : nil },
                set: { model.pendingAction = $0 })
        ) { action in
            model.perform(action, using: client)
        }
    }

    /// Asks before going ahead with `pending`, naming the job and saying what will happen.
    ///
    /// An alert rather than an action sheet: these are asked from swipes, menus and
    /// buttons alike, and an alert reads the same from all of them, with Cancel as the default.
    func cronJobConfirmation(_ pending: Binding<CronJobAction?>, perform: @escaping (CronJobAction) -> Void) -> some View {
        alert(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { pending.wrappedValue != nil },
                set: { if !$0 { pending.wrappedValue = nil } }),
            presenting: pending.wrappedValue
        ) { action in
            Button(action.confirmLabel, role: action.isDestructive ? .destructive : nil) { perform(action) }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message())
        }
    }
}
