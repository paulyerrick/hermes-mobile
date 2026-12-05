import HermesKit
import SwiftUI

// The two things Hermes can stop and wait for: permission to do something
// risky, and answers to its own questions. Both take the composer's place at
// the bottom of the chat, so they are on screen wherever the transcript is
// scrolled to.

/// The explanatory part of a prompt. It takes the height of its content up to
/// `maxHeight` and scrolls inside itself beyond that, so the buttons under it
/// are always on screen.
struct ChatPromptBody<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                // Keeps a focused field clear of the edge it scrolls up to.
                .padding(.bottom, Spacing.xs)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    contentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(onAppear: true)
        // One pass at a single point lets the content report its height first.
        .frame(height: contentHeight > 0 ? min(contentHeight, max(maxHeight, Layout.minTapTarget * 2)) : 1)
        .opacity(contentHeight > 0 ? 1 : 0)
    }
}

/// A prompt's two parts: the explanation, and the buttons that answer it.
///
/// Normally the buttons stay put and only the explanation scrolls when it is
/// long. At accessibility text sizes the buttons alone would fill the screen,
/// so there the whole prompt scrolls as one and reads top to bottom.
struct ChatPromptLayout<Explanation: View, Actions: View>: View {
    /// The height of the chat screen that is visible right now (less while the keyboard is up).
    let availableHeight: CGFloat
    /// Room to keep for the buttons and a strip of transcript when the buttons stay put.
    let reserve: CGFloat
    @ViewBuilder var explanation: Explanation
    @ViewBuilder var actions: Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ChatPromptBody(maxHeight: availableHeight - Layout.minTapTarget * 2) {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    explanation
                    actions
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ChatPromptBody(maxHeight: availableHeight - reserve) { explanation }
                actions
            }
        }
    }
}

// MARK: - Approval

/// Hermes wants to do something that needs the owner's OK: what it is, why it
/// was flagged, and the answers on offer in plain words.
struct ChatApprovalPanel: View {
    let approval: ApprovalRequest
    let agentName: String
    /// The visible height of the chat screen; the panel sizes itself to leave some transcript showing.
    let availableHeight: CGFloat
    let answer: (ApprovalChoice) -> Void

    /// Three rows of buttons, the panel's padding and a strip of transcript.
    private static let reserve: CGFloat = 320
    /// The narrowest panel in which two of the longer answers sit side by side
    /// without either label wrapping. It grows with the text.
    @ScaledMetric(relativeTo: .headline) private var sideBySideWidth: CGFloat = 460

    /// The buttons ignore taps for a moment after the panel appears, so a tap
    /// meant for the composer that was just here cannot approve anything.
    @State private var isArmed = false
    @State private var confirmsAlways = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var title: String {
        switch approval.kind {
        case "command": "\(agentName) wants to run a command"
        case "access": "\(agentName) wants to use a folder"
        case "network": "\(agentName) wants to reach a website"
        default: "\(agentName) needs your OK"
        }
    }

    /// The command, folder or site in question.
    private var subject: String? {
        switch approval.kind {
        case "access": approval.path ?? approval.command.threadsTrimmed
        case "network": approval.host ?? approval.command.threadsTrimmed
        default: approval.command.threadsTrimmed
        }
    }

    private var grants: [ApprovalChoice] { approval.choices.filter { $0 != .deny } }
    private var offersDeny: Bool { approval.choices.contains(.deny) }

    var body: some View {
        ChatPromptLayout(availableHeight: availableHeight, reserve: Self.reserve) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Label {
                    Text(title)
                        .font(.hermesHeadline)
                        .foregroundStyle(.hermesInk)
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.hermesWarn)
                }
                .accessibilityAddTraits(.isHeader)

                if let reason = approval.description.threadsTrimmed {
                    Text(reason)
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let subject {
                    ChatPromptSubject(text: subject)
                }
                if let risk = approval.risk {
                    Label {
                        Text(risk)
                            .foregroundStyle(.hermesInk)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.hermesWarn)
                    }
                    .font(.hermesFootnote)
                }
            }
        } actions: {
            choices
                .allowsHitTesting(isArmed)
        }
        .task(id: approval.id) {
            isArmed = false
            try? await Task.sleep(for: .milliseconds(700))
            isArmed = !Task.isCancelled
        }
        .confirmationDialog("Always allow this?", isPresented: $confirmsAlways, titleVisibility: .visible) {
            Button("Always allow") { answer(.always) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(agentName) saves this as a rule and stops asking before requests like it, in every thread.")
        }
    }

    @ViewBuilder private var choices: some View {
        let primary = grants.first
        let others = Array(grants.dropFirst())
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: Spacing.sm) {
                if let primary { button(primary, style: .primary) }
                ForEach(others, id: \.self) { button($0, style: .secondary) }
                if offersDeny { button(.deny, style: .secondary) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                // A wide column (beside the thread list): the lasting grants share a row,
                // which hands a row's height back to the transcript.
                if others.count == 2 {
                    VStack(spacing: Spacing.sm) {
                        HStack(spacing: Spacing.sm) {
                            if offersDeny { button(.deny, style: .secondary) }
                            if let primary { button(primary, style: .primary) }
                        }
                        HStack(spacing: Spacing.sm) {
                            ForEach(others, id: \.self) { button($0, style: .secondary) }
                        }
                    }
                    .frame(minWidth: sideBySideWidth)
                }
                VStack(spacing: Spacing.sm) {
                    HStack(spacing: Spacing.sm) {
                        if offersDeny { button(.deny, style: .secondary) }
                        if let primary { button(primary, style: .primary) }
                    }
                    ForEach(others, id: \.self) { button($0, style: .secondary) }
                }
            }
        }
    }

    private enum Prominence { case primary, secondary }

    @ViewBuilder private func button(_ choice: ApprovalChoice, style: Prominence) -> some View {
        let action = {
            if choice == .always {
                confirmsAlways = true
            } else {
                answer(choice)
            }
        }
        switch style {
        case .primary:
            Button(Self.label(choice), action: action)
                .buttonStyle(.hermesPrimary)
        case .secondary:
            Button(Self.label(choice), role: choice == .deny ? .destructive : nil, action: action)
                .buttonStyle(.hermesSecondary)
        }
    }

    static func label(_ choice: ApprovalChoice) -> String {
        switch choice {
        case .once: "Allow once"
        case .session: "Allow for this thread"
        case .always: "Always allow…"
        case .deny: "Deny"
        }
    }
}

/// The command, folder or site an approval is about: monospaced, wrapped so
/// the whole of it can be read without scrolling sideways.
private struct ChatPromptSubject: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.hermesMonoSmall)
            .foregroundStyle(.hermesInk)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.md)
            .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Questions

/// Questions Hermes is asking before it carries on. Each has suggested answers
/// to pick from, a field to type one, or both.
struct ChatClarifyPanel: View {
    let request: ClarifyRequest
    let agentName: String
    /// The visible height of the chat screen; the panel sizes itself to leave some transcript showing.
    let availableHeight: CGFloat
    /// Answers keyed by question id; unanswered questions are left out.
    let submit: ([String: String]) -> Void
    let skip: () -> Void

    @State private var picked: [String: [String]] = [:]
    @State private var typed: [String: String] = [:]
    /// The question whose text field has the keyboard.
    @FocusState private var focusedQuestion: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// One row of buttons, the panel's padding and a strip of transcript.
    private static let reserve: CGFloat = 150

    private var answers: [String: String] {
        var answers: [String: String] = [:]
        for question in request.questions {
            var parts = picked[question.id] ?? []
            if let own = typed[question.id]?.threadsTrimmed { parts.append(own) }
            if !parts.isEmpty { answers[question.id] = parts.joined(separator: ", ") }
        }
        return answers
    }

    var body: some View {
        let answers = answers
        ChatPromptLayout(availableHeight: availableHeight, reserve: Self.reserve) {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Label {
                    Text(request.questions.count == 1 ? "\(agentName) has a question" : "\(agentName) has \(request.questions.count) questions")
                        .font(.hermesHeadline)
                        .foregroundStyle(.hermesInk)
                } icon: {
                    Image(systemName: "questionmark.bubble.fill")
                        .foregroundStyle(.hermesAccent)
                }
                .accessibilityAddTraits(.isHeader)

                ForEach(request.questions) { question in
                    questionView(question)
                }
            }
        } actions: {
            let send = Button(request.questions.count == 1 ? "Send answer" : "Send answers") { submit(answers) }
                .buttonStyle(.hermesPrimary)
                .disabled(answers.isEmpty)
            let skipButton = Button("Skip", action: skip)
                .buttonStyle(.hermesSecondary)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: Spacing.sm) {
                    send
                    skipButton
                }
            } else {
                HStack(spacing: Spacing.sm) {
                    skipButton
                    send
                }
            }
        }
        #if DEBUG
        // `-debugFlags focus`: put the keyboard up on the first question, for a simulator check.
        .task { if ThreadsDebug.has("focus") { focusedQuestion = request.questions.first?.id } }
        #endif
    }

    private func questionView(_ question: ClarifyQuestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(question.question)
                .font(.hermesCallout.weight(.semibold))
                .foregroundStyle(.hermesInk)
                .fixedSize(horizontal: false, vertical: true)
            if question.multiSelect, !question.choices.isEmpty {
                Text("Pick any that apply.")
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
            }
            ForEach(question.choices, id: \.self) { choice in
                choiceRow(choice, in: question)
            }
            TextField(question.choices.isEmpty ? "Your answer" : "Or type your own", text: typedBinding(question), axis: .vertical)
                .lineLimit(1...4)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .focused($focusedQuestion, equals: question.id)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .frame(minHeight: Layout.minTapTarget)
                .background(.hermesSurface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(.hermesHairline))
                .padding(.top, Spacing.xs)
        }
    }

    private func choiceRow(_ choice: String, in question: ClarifyQuestion) -> some View {
        let isPicked = picked[question.id]?.contains(choice) == true
        let symbol = question.multiSelect
            ? (isPicked ? "checkmark.square.fill" : "square")
            : (isPicked ? "largecircle.fill.circle" : "circle")
        return Button {
            pick(choice, in: question)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Image(systemName: symbol)
                    .foregroundStyle(isPicked ? Color.hermesAccent : Color.hermesInkTertiary)
                Text(choice)
                    .foregroundStyle(.hermesInk)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .font(.hermesBody)
            .frame(minHeight: Layout.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func pick(_ choice: String, in question: ClarifyQuestion) {
        var current = picked[question.id] ?? []
        if let index = current.firstIndex(of: choice) {
            current.remove(at: index)
        } else if question.multiSelect {
            current.append(choice)
        } else {
            // One answer per question: a pick replaces whatever was picked or typed.
            current = [choice]
            typed[question.id] = nil
        }
        picked[question.id] = current
    }

    private func typedBinding(_ question: ClarifyQuestion) -> Binding<String> {
        Binding(
            get: { typed[question.id] ?? "" },
            set: { text in
                typed[question.id] = text
                if !question.multiSelect, text.threadsTrimmed != nil { picked[question.id] = nil }
            })
    }
}

#Preview("Approval") {
    ChatApprovalPanel(
        approval: ApprovalRequest(
            id: "a1", command: "rm -rf ~/Library/Caches/hermes/tmp", description: "This command deletes files and folders without asking.",
            risk: "Deleted files do not go to the Trash."),
        agentName: "Hermes", availableHeight: 700, answer: { _ in })
        .padding(Layout.screenMargin)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background(.hermesBackground)
}

#Preview("Questions") {
    ScrollView {
        ChatClarifyPanel(
            request: ClarifyRequest(id: "c1", questions: [
                ClarifyQuestion(id: "q1", question: "Which calendar should the reminder go on?", choices: ["Work", "Personal", "Family"]),
                ClarifyQuestion(id: "q2", question: "Who should be invited?", choices: ["Just me", "The whole team"], multiSelect: true),
                ClarifyQuestion(id: "q3", question: "Anything to add to the invitation?"),
            ]),
            agentName: "Hermes", availableHeight: 700, submit: { _ in }, skip: {})
            .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
