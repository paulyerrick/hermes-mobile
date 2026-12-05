import HermesKit
import SwiftUI

/// The sheet that creates a scheduled job: a name, what Hermes should do, when, and where the result goes.
struct NewCronJobView: View {
    let model: AutomationsModel
    /// Called with the job Hermes created, after the sheet has closed.
    let onCreated: (CronJob) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var form: NewCronJobForm
    @State private var deliveryOptions: [CronDeliveryOption]
    @State private var savesAtOnce: Bool
    @State private var startsAtBottom: Bool
    @FocusState private var focus: Field?
    /// The glyph column beside each destination; grows with the text so large glyphs stay inside it.
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 28

    private enum Field: Hashable { case name, prompt, expression }
    private enum Anchor: Hashable { case failure, end }

    /// - Parameters:
    ///   - form: Starting values; a fresh form by default.
    ///   - deliveryOptions: Destinations to offer until the Mac's own list arrives.
    ///   - savesAtOnce: DEBUG routes set this to create the job as soon as the sheet is up.
    ///   - startsAtBottom: DEBUG routes set this to open scrolled to the end of the form.
    init(
        model: AutomationsModel, form: NewCronJobForm = NewCronJobForm(), deliveryOptions: [CronDeliveryOption] = [.local],
        savesAtOnce: Bool = false, startsAtBottom: Bool = false, onCreated: @escaping (CronJob) -> Void
    ) {
        self.model = model
        self.onCreated = onCreated
        _form = State(initialValue: form)
        _deliveryOptions = State(initialValue: deliveryOptions)
        _savesAtOnce = State(initialValue: savesAtOnce)
        _startsAtBottom = State(initialValue: startsAtBottom)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        if let failure = form.failure {
                            InlineBanner(.error, "Couldn’t create the job", message: failure)
                                .id(Anchor.failure)
                        }
                        nameSection
                        promptSection
                        scheduleSection
                        botSection
                        deliverySection
                        pausedSection
                            .id(Anchor.end)
                    }
                    .padding(.horizontal, Layout.screenMargin)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.xl)
                    .frame(maxWidth: Layout.readableWidth)
                    .frame(maxWidth: .infinity)
                }
                // A refusal from the Mac is shown at the top; bring it into view.
                .onChange(of: form.failure) { _, failure in
                    if failure != nil { proxy.scrollTo(Anchor.failure, anchor: .top) }
                }
                .task {
                    guard startsAtBottom else { return }
                    startsAtBottom = false
                    try? await Task.sleep(for: .milliseconds(900))
                    proxy.scrollTo(Anchor.end, anchor: .bottom)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .hermesScreenBackground()
            .safeAreaInset(edge: .bottom, spacing: 0) { createBar }
            .navigationTitle("New scheduled job")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .interactiveDismissDisabled(form.isSaving)
            // Each bot has its own channels, so the choices follow the bot.
            .task(id: form.profile) { await loadDeliveryOptions() }
            .task {
                guard savesAtOnce else { return }
                savesAtOnce = false
                await create()
            }
        }
    }

    // MARK: Sections

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Name")
            TextField("Morning briefing", text: $form.name)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .onSubmit { focus = .prompt }
                .automationsField()
                .accessibilityLabel("Name")
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("What should Hermes do?")
            TextField("Summarize my unread email and tell me what needs a reply.", text: $form.prompt, axis: .vertical)
                .lineLimit(4...12)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .focused($focus, equals: .prompt)
                .automationsField()
                .accessibilityLabel("What should Hermes do?")
        }
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Schedule")
            presetPicker

            if form.preset == .weekly {
                AutomationsFormRow("Day") {
                    Picker("Day", selection: $form.weekday) {
                        ForEach(CronSchedulePreset.weekdayChoices, id: \.number) { day in
                            Text(day.name).tag(day.number)
                        }
                    }
                    .labelsHidden()
                    .tint(.hermesAccent)
                }
                Hairline()
            }

            if form.preset == .advanced {
                TextField("0 9 * * 1-5", text: $form.advancedExpression)
                    .font(.hermesMono)
                    .foregroundStyle(.hermesInk)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.numbersAndPunctuation)
                    .focused($focus, equals: .expression)
                    .automationsField()
                    .accessibilityLabel("Schedule expression")
            } else {
                AutomationsFormRow("Time") {
                    DatePicker("Time", selection: $form.time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                Hairline()
            }

            scheduleReading
        }
    }

    @ViewBuilder private var presetPicker: some View {
        let picker = Picker("Repeats", selection: $form.preset) {
            ForEach(CronSchedulePreset.allCases) { preset in
                Text(preset.title).tag(preset)
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            // Four words do not fit side by side at the largest sizes.
            AutomationsFormRow("Repeats") {
                picker.pickerStyle(.menu).labelsHidden().tint(.hermesAccent)
            }
            Hairline()
        } else {
            picker.pickerStyle(.segmented).labelsHidden()
        }
    }

    /// The schedule read back in plain language as it is entered.
    @ViewBuilder private var scheduleReading: some View {
        let schedule = form.schedule
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if schedule.isEmpty {
                Text("Five fields: minute, hour, day of month, month, day of week. For example 0 9 * * 1-5 runs at 9:00 AM on weekdays. Hermes also takes intervals like every 2h.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            } else if let phrase = form.schedulePhrase {
                Text(phrase)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesInk)
                    .accessibilityLabel("Reads as: \(phrase)")
                if form.preset != .advanced {
                    Text(schedule)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInkTertiary)
                        .accessibilityLabel("Expression: \(schedule)")
                }
            } else {
                Text("This app can’t put that into plain language. Hermes checks it when you create the job and says if it isn’t a schedule.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            }
            Text("Times are on your Mac’s clock.")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Which bot runs the job. Only asked when the Mac has more than one.
    @ViewBuilder private var botSection: some View {
        // The showcase set has one bot of its own; the paired Mac's bots are not part of it.
        if app.hasMultipleProfiles, !model.isShowcase {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Bot")
                AutomationsFormRow("Runs as") {
                    Picker("Bot", selection: $form.profile) {
                        ForEach(app.profiles) { profile in
                            Text(profile.title).tag(Optional(profile.name))
                        }
                    }
                    .labelsHidden()
                    .tint(.hermesAccent)
                }
                Hairline()
            }
            .onAppear {
                if form.profile == nil { form.profile = app.profiles.first(where: \.isDefault)?.name }
            }
        }
    }

    private var deliverySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Send the result to")
                .padding(.bottom, Spacing.sm)
            ForEach(deliveryOptions) { option in
                Button {
                    form.deliver = option.id
                } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: option.symbol)
                            .font(.hermesBody)
                            .foregroundStyle(.hermesInkSecondary)
                            .frame(width: iconColumn)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(option.title)
                                .font(.hermesBody)
                                .foregroundStyle(.hermesInk)
                            if !option.isReady {
                                Text("No home chat is set for it on the Mac yet")
                                    .font(.hermesFootnote)
                                    .foregroundStyle(.hermesWarn)
                            }
                        }
                        Spacer(minLength: Spacing.sm)
                        if form.deliver == option.id {
                            Image(systemName: "checkmark")
                                .font(.hermesBody.weight(.semibold))
                                .foregroundStyle(.hermesAccent)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: Layout.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(form.deliver == option.id ? .isSelected : [])
                Hairline()
            }
        }
    }

    private var pausedSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Toggle(isOn: $form.startsPaused) {
                Text("Start paused")
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
            }
            .tint(.hermesAccentFill)
            .frame(minHeight: Layout.minTapTarget)
            Text("Create it now and resume it from its page when you’re ready.")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkSecondary)
        }
    }

    /// The one action, pinned where a thumb reaches it.
    private var createBar: some View {
        VStack(spacing: Spacing.sm) {
            Hairline()
            if let missing = form.missing {
                Text(missing)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            Button {
                Task { await create() }
            } label: {
                if form.isSaving {
                    HStack(spacing: Spacing.sm) {
                        ProgressView().tint(.hermesOnAccent)
                        Text("Creating…")
                    }
                } else {
                    Text(form.startsPaused ? "Create paused job" : "Create job")
                }
            }
            .buttonStyle(.hermesPrimary)
            .disabled(!form.canSave)
            .padding(.horizontal, Layout.screenMargin)
            .padding(.bottom, Spacing.sm)
            // The same column as the fields above, so the button lines up with them in a wide sheet.
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(.hermesBackground)
    }

    // MARK: Actions

    private func create() async {
        focus = nil
        guard let job = await form.save(into: model, using: app.client) else { return }
        dismiss()
        onCreated(job)
    }

    /// Asks the Mac which channels a job can deliver to. Until it answers, results can only stay on the Mac.
    private func loadDeliveryOptions() async {
        guard !model.isSample, let client = app.client,
              let response = try? await client.get("/api/cron/delivery-targets", query: ["profile": form.profile], as: JSONValue.self)
        else { return }
        let options = CronDeliveryOption.options(from: response)
        deliveryOptions = options
        if !options.contains(where: { $0.id == form.deliver }) { form.deliver = CronDeliveryOption.local.id }
    }
}

/// A labelled control on one line of the form; the control drops below the label at the largest text sizes.
private struct AutomationsFormRow<Control: View>: View {
    let label: String
    private let control: Control

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    text
                    control
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Spacing.md) {
                    text
                    Spacer(minLength: Spacing.sm)
                    control
                }
            }
        }
        .frame(minHeight: Layout.minTapTarget)
    }

    private var text: some View {
        Text(label)
            .font(.hermesBody)
            .foregroundStyle(.hermesInk)
    }
}

private extension View {
    /// The sunken box a text field sits in, as on the pairing screens.
    func automationsField() -> some View {
        padding(Spacing.md)
            .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

#if DEBUG
#Preview("New scheduled job") {
    NewCronJobView(
        model: AutomationsDebug.sampleModel(), deliveryOptions: AutomationsDebug.sampleDeliveryOptions
    ) { _ in }
    .environment(AppModel.preview(status: .connected))
}

#Preview("New scheduled job, advanced") {
    NewCronJobView(
        model: AutomationsDebug.sampleModel(), form: AutomationsDebug.form(route: ["advanced"]),
        deliveryOptions: AutomationsDebug.sampleDeliveryOptions
    ) { _ in }
    .environment(AppModel.preview(status: .connected))
}
#endif
