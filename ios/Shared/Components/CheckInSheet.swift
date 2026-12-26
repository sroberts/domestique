import Accessibility
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

// The check-in after a workout (CheckIn.svelte): a few questions, one tap
// each. Every tap saves; Skip records a pass so nothing asks again. Answered,
// it folds to one line with Change. Online-only, like the PWA: a save that
// fails says so and the next tap tries again.
//
// `CheckInSection` sits in a screen's flow (Today's pending check-in, an
// activity, a session's summary). `CheckInSheet` asks the same questions in a
// sheet, for places with no room for them (a row's context menu).

/// The check-in, inline. Give it `.id(target)` where the workout can change
/// under it, so a new workout starts with fresh answers.
struct CheckInSection: View {
    @State private var model: CheckInModel
    private let session: Bool
    private let heading: String
    private let sub: String?

    /// Loads the questions and any check-in from the server first.
    /// - Parameters:
    ///   - session: a lifting session: "Body?" rather than "Legs?".
    ///   - heading: the question while it's asked, e.g. `CheckInText.askText`.
    ///   - sub: a line under the heading naming the workout.
    ///   - onDone: after Done or Skip has saved.
    init(
        _ target: CheckInTarget, api: APIClient, session: Bool = false, heading: String = "How did it go?",
        sub: String? = nil, onDone: (() -> Void)? = nil
    ) {
        _model = State(initialValue: CheckInModel(target: target, api: api, loaded: nil, onDone: onDone))
        self.session = session
        self.heading = heading
        self.sub = sub
    }

    /// Starts from what a screen already fetched (`ActivityDetail.checkin`,
    /// a summary's `checkIn(.session(id))`).
    init(
        _ target: CheckInTarget, api: APIClient, response: CheckInResponse, session: Bool = false,
        heading: String = "How did it go?", sub: String? = nil, onDone: (() -> Void)? = nil
    ) {
        _model = State(initialValue: CheckInModel(
            target: target, api: api,
            loaded: .init(questions: response.questions, initial: response.checkin, srpe: response.srpe ?? 0),
            onDone: onDone
        ))
        self.session = session
        self.heading = heading
        self.sub = sub
    }

    /// Starts from questions alone, as Today's pending check-in has them.
    init(
        _ target: CheckInTarget, api: APIClient, questions: [Question], session: Bool = false,
        heading: String = "How did it go?", sub: String? = nil, onDone: (() -> Void)? = nil
    ) {
        _model = State(initialValue: CheckInModel(
            target: target, api: api, loaded: .init(questions: questions, initial: nil, srpe: 0), onDone: onDone
        ))
        self.session = session
        self.heading = heading
        self.sub = sub
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Space.s2)
                    .accessibilityLabel("Loading the check-in")
            case .failed:
                // As the PWA: with no check-in to show, there's nothing to say.
                EmptyView()
            case .ready:
                VStack(alignment: .leading, spacing: Space.s3) {
                    Rule(strong: true)
                        .padding(.bottom, Space.s1)
                    CheckInContent(model: model, session: session, heading: heading, sub: sub)
                }
            }
        }
        .task { await model.loadIfNeeded() }
    }
}

/// The check-in in a sheet: the questions straight away, Done in the toolbar.
/// Present it with `.sheet`; it dismisses itself after Done or Skip.
struct CheckInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: CheckInModel
    private let session: Bool
    private let heading: String
    private let sub: String?

    /// - Parameters: as `CheckInSection`'s.
    init(
        _ target: CheckInTarget, api: APIClient, session: Bool = false, heading: String = "How did it go?",
        sub: String? = nil, onDone: (() -> Void)? = nil
    ) {
        _model = State(initialValue: CheckInModel(target: target, api: api, loaded: nil, onDone: onDone, editing: true))
        self.session = session
        self.heading = heading
        self.sub = sub
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch model.phase {
                    case .loading:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, Space.s7)
                            .accessibilityLabel("Loading the check-in")
                    case .failed:
                        VStack(alignment: .leading, spacing: Space.s3) {
                            Text("Couldn't load the check-in. Check the connection.")
                                .font(.bodyText)
                                .foregroundStyle(.ink)
                            Button("Try again") { Task { await model.reload() } }
                                .buttonStyle(.standard)
                        }
                    case .ready:
                        CheckInContent(model: model, session: session, heading: heading, sub: sub, showsHeading: false)
                    }
                }
                .padding(Space.gutter)
                .frame(maxWidth: PageWidth.narrow, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(.bg)
            .navigationTitle(heading)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Every tap has saved already; this only closes.
                    Button("Close") { dismiss() }
                }
            }
        }
        .task { await model.loadIfNeeded() }
        .onChange(of: model.editing) { _, editing in
            if !editing { dismiss() }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

// MARK: - Content

/// Asking, folded with Change, or "No check-in": the three states of both.
private struct CheckInContent: View {
    @Bindable var model: CheckInModel
    let session: Bool
    let heading: String
    let sub: String?
    var showsHeading = true

    var body: some View {
        if model.editing {
            asking
        } else if CheckInText.answered(model.answers) {
            folded
        } else {
            none
        }
    }

    // MARK: Asking

    private var asking: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            VStack(alignment: .leading, spacing: Space.s1) {
                if showsHeading {
                    Text(heading)
                        .font(.bodyStrong)
                        .foregroundStyle(.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                if let sub, !sub.isEmpty {
                    Text(sub)
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                }
            }
            // One question first ("How hard?"); the rest open once it's
            // answered, or straight away for a check-in that has answers.
            let texts = CheckInText.questionTexts(model.questions, session: session)
            ForEach(model.revealed ? texts : Array(texts.prefix(1)), id: \.k) { q in
                QuestionView(question: q, model: model)
            }
            notes
            actions
        }
        .sensoryFeedback(.selection, trigger: model.taps)
    }

    @ViewBuilder
    private var notes: some View {
        if model.notesOpen {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Notes").dataLabel()
                TextField("Notes", text: $model.notes, prompt: Text("Anything else"), axis: .vertical)
                    .font(.bodyText)
                    .foregroundStyle(.ink)
                    .lineLimit(2...8)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .frame(minHeight: Tap.min)
                    .background(.bg, in: .rect(cornerRadius: Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
            }
        } else if model.revealed {
            Button("Add a note") { model.notesOpen = true }
                .buttonStyle(LinkButtonStyle())
        }
    }

    private var actions: some View {
        HStack(spacing: Space.s3) {
            if CheckInText.answered(model.answers) {
                Button { Task { await model.done() } } label: {
                    // Workout-sized, less the style's own padding.
                    Text("Done").frame(minWidth: 112 - 2 * Space.s4, minHeight: Tap.workout - 2 * Space.s2)
                }
                .buttonStyle(.standard)
            } else {
                // A quiet text button: its words line up with the questions.
                Button { Task { await model.skip() } } label: {
                    Text("Skip").frame(minHeight: Tap.workout - 2 * Space.s2)
                }
                .buttonStyle(.quiet)
                .padding(.leading, -Space.s2)
            }
            Text(model.status.text)
                .font(.smallText)
                .foregroundStyle(model.status == .error ? Color.dangerInk : .inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Folded

    private var folded: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text("\(label) \(felt)\(load)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button("Change") { model.editing = true }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityLabel("Change how it felt")
            }
            if !model.notes.isEmpty {
                Text(model.notes)
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How it felt")
    }

    /// "HOW IT FELT", as a data label inside a sentence.
    private var label: Text {
        Text("How it felt".uppercased()).font(.label).tracking(0.96).foregroundStyle(.inkMuted)
    }

    private var felt: Text {
        Text(CheckInText.feltText(model.answers, session: session)).font(.bodyText).foregroundStyle(.ink)
    }

    private var load: Text {
        Text(model.srpe > 0 ? " · \(model.srpe) sRPE" : "").font(.monoBody).foregroundStyle(.inkMuted)
    }

    private var none: some View {
        HStack(spacing: Space.s3) {
            Text("No check-in.")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Say how it went") { model.editing = true }
                .buttonStyle(LinkButtonStyle())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How it felt")
    }
}

/// One question and its answers in equal columns: four across, or five as
/// three and two, so the last is never orphaned at full width looking loudest.
private struct QuestionView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let question: QuestionText
    @Bindable var model: CheckInModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(question.label).dataLabel()
                .accessibilityAddTraits(.isHeader)
            let count = question.answers.count > 4 ? 3 : question.answers.count
            let columns = typeSize.isAccessibilitySize ? min(count, 2) : count
            Grid(horizontalSpacing: Space.s1, verticalSpacing: Space.s1) {
                ForEach(Array(rows(columns).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row, id: \.v) { answer in
                            Chip(label: answer.label, selected: model.answer(question.k) == answer.v) {
                                model.pick(question.k, answer.v)
                            }
                        }
                        // Keep the columns even on a short last row.
                        ForEach(0..<(columns - row.count), id: \.self) { _ in
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        }
                    }
                }
            }
            if question.k == .pain && model.hurting {
                FlowLayout(spacing: Space.s1) {
                    ForEach(CheckInText.bodyParts, id: \.v) { part in
                        Chip(label: part.label, selected: model.parts.contains(part.v), small: true) {
                            model.togglePart(part.v)
                        }
                    }
                }
                .padding(.top, Space.s1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Where")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func rows(_ columns: Int) -> [[QuestionText.Answer]] {
        stride(from: 0, to: question.answers.count, by: max(columns, 1)).map {
            Array(question.answers[$0..<min($0 + columns, question.answers.count)])
        }
    }
}

/// An answer: outlined at rest, inverted to ink when chosen. Workout-sized
/// for the answers, everyday-sized for body parts.
private struct Chip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let selected: Bool
    var small = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(small ? .smallText : .bodyStrong)
                .multilineTextAlignment(.center)
                .foregroundStyle(selected ? Color.bg : .ink)
                .padding(.horizontal, Space.s2)
                .padding(.vertical, Space.s1)
                .frame(maxWidth: small ? nil : .infinity, minHeight: small ? Tap.min : Tap.workout)
                .background(selected ? Color.ink : .bg, in: .rect(cornerRadius: Radius.m))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.m)
                        .strokeBorder(selected ? Color.ink : .lineStrong, lineWidth: RuleWidth.hairline)
                )
                .contentShape(.rect(cornerRadius: Radius.m))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(Motion.state(reduceMotion: reduceMotion), value: selected)
    }
}

/// The PWA's underlined text link: Change, Add a note, Say how it went.
private struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.smallStrong)
            .underline()
            .foregroundStyle(.inkMuted)
            .frame(minHeight: Tap.min)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Model

/// The check-in's answers and their saving. Owns its copy of the answers
/// from the moment it has them, like the PWA's card.
@MainActor
@Observable
final class CheckInModel {
    enum Phase { case loading, failed, ready }

    enum Status: Equatable {
        case idle, saving, saved, error

        var text: String {
            switch self {
            case .idle: ""
            case .saving: "Saving…"
            case .saved: "Saved"
            case .error: "Couldn't save. Check the connection."
            }
        }
    }

    struct Loaded {
        var questions: [Question]
        var initial: CheckIn?
        var srpe: Int
    }

    private(set) var phase: Phase = .loading
    private(set) var questions: [Question] = []
    private(set) var answers = CheckIn()
    private(set) var srpe = 0
    private(set) var status: Status = .idle
    var editing = false
    var notesOpen = false
    private(set) var revealed = false

    /// The note, saved a moment after typing stops.
    var notes: String {
        get { answers.notes ?? "" }
        set {
            answers.notes = String(newValue.prefix(500))
            soon()
        }
    }

    var parts: [String] { answers.where ?? [] }
    /// Counts taps on answers, for the selection haptic (typing a note isn't one).
    private(set) var taps = 0
    var hurting: Bool { answers.pain == "niggle" || answers.pain == "pain" }

    private let target: CheckInTarget
    private let api: APIClient
    private let onDone: (() -> Void)?
    private let startEditing: Bool
    private var pending: Task<Void, Never>?

    init(target: CheckInTarget, api: APIClient, loaded: Loaded?, onDone: (() -> Void)?, editing: Bool = false) {
        self.target = target
        self.api = api
        self.onDone = onDone
        self.startEditing = editing
        if let loaded { start(loaded) }
    }

    func loadIfNeeded() async {
        guard phase == .loading else { return }
        await reload()
    }

    func reload() async {
        phase = .loading
        do {
            let r = try await api.checkIn(target)
            start(.init(questions: r.questions, initial: r.checkin, srpe: r.srpe ?? 0))
        } catch is CancellationError {
            // The view went away; it loads again if it comes back.
        } catch {
            phase = .failed
        }
    }

    private func start(_ l: Loaded) {
        questions = l.questions
        let c = l.initial ?? CheckIn()
        answers = c
        srpe = l.srpe
        editing = startEditing || (!CheckInText.answered(l.initial) && l.initial?.skipped != true)
        revealed = CheckInText.answered(l.initial)
        notesOpen = !(l.initial?.notes ?? "").isEmpty
        phase = .ready
    }

    func answer(_ k: Question) -> String? {
        switch k {
        case .effort: answers.effort
        case .legs: answers.legs
        case .plan: answers.plan
        case .pain: answers.pain
        case .fuel: answers.fuel
        case .unknown: nil
        }
    }

    /// A tap on an answer; a second tap on the same one clears it.
    func pick(_ k: Question, _ v: String) {
        let next = answer(k) == v ? "" : v
        switch k {
        case .effort: answers.effort = next
        case .legs: answers.legs = next
        case .plan: answers.plan = next
        case .pain: answers.pain = next
        case .fuel: answers.fuel = next
        case .unknown: return
        }
        taps += 1
        revealed = true
        if k == .pain && !hurting { answers.where = [] }
        soon()
    }

    /// Up to four body parts, with a niggle or pain.
    func togglePart(_ v: String) {
        taps += 1
        let w = parts
        if w.contains(v) {
            answers.where = w.filter { $0 != v }
        } else if w.count < 4 {
            answers.where = w + [v]
        }
        soon()
    }

    func done() async {
        if await save(body()) {
            editing = false
            onDone?()
        }
    }

    func skip() async {
        if await save(CheckIn(skipped: true)) {
            answers.skipped = true
            editing = false
            onDone?()
        }
    }

    /// Saves 400 ms after the last change, so a run of taps is one PUT.
    private func soon() {
        pending?.cancel()
        status = .saving
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            // This task is `pending`: let it go first, or save()'s cancel
            // would cancel this very request.
            self.pending = nil
            _ = await self.save(self.body())
        }
    }

    /// The answers alone: what the PUT replaces the check-in with.
    private func body() -> CheckIn {
        CheckIn(
            effort: answers.effort, legs: answers.legs, plan: answers.plan, pain: answers.pain,
            where: answers.where, fuel: answers.fuel, notes: answers.notes
        )
    }

    private func save(_ c: CheckIn) async -> Bool {
        pending?.cancel()
        status = .saving
        do {
            let r = try await api.saveCheckIn(target, c)
            srpe = r.srpe ?? 0
            status = .saved
            return true
        } catch {
            status = .error
            AccessibilityNotification.Announcement(Status.error.text).post()
            return false
        }
    }
}

// MARK: - Previews

#if DEBUG
private let previewAPI = APIClient(config: { nil })
private let previewQuestions: [Question] = [.effort, .legs, .plan, .pain, .fuel]

#Preview("Check-in, asking") {
    ScrollView {
        CheckInSection(
            .activity("a1"), api: previewAPI, questions: previewQuestions,
            heading: "How was this morning's ride?", sub: "Morning ride · 07:12 · 1 h 30 min"
        )
        .padding(Space.gutter)
    }
    .background(.bg)
}

#Preview("Check-in, folded") {
    let response = try! JSONDecoder().decode(CheckInResponse.self, from: Data("""
    {"questions":["effort","legs","plan","pain","fuel"],"minutes":52,"srpe":364,
     "checkin":{"effort":"hard","legs":"heavy","pain":"niggle","where":["knee"],"notes":"Left knee after the split squats."}}
    """.utf8))
    ScrollView {
        CheckInSection(.session("s1"), api: previewAPI, response: response, session: true, heading: "How did that go?")
            .padding(Space.gutter)
    }
    .background(.bg)
}

#Preview("Check-in, sheet") {
    Color.bg.sheet(isPresented: .constant(true)) {
        CheckInSheet(.activity("a1"), api: previewAPI, heading: "How was yesterday's run?")
    }
}
#endif
