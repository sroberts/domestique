import DomestiqueCore
import DomestiqueDesign
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The live lifting session, set by set. Presented, never pushed: over
/// everything on iOS, in its own window on the Mac. Once it's finished the
/// summary takes its place.
struct SessionScreen: View {
    let id: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    @State private var model: SessionModel?
    /// The session the summary shows, once a merge has made this one another.
    @State private var summaryID: String?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.bg)
            .task(id: id) {
                let m = model ?? SessionModel(id: id, app: app)
                model = m
                #if DEBUG
                await debugBegin()
                #endif
                await m.load()
                #if DEBUG
                async let steps: Void = m.runDebugSteps()
                await m.runClock()
                await steps
                #else
                await m.runClock()
                #endif
            }
            #if os(iOS)
            // A phone propped on the rack stays awake while the session is open,
            // and the band streams heart rate to it.
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
                app.band?.wantLiveHR(true)
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                app.band?.wantLiveHR(false)
            }
            .onChange(of: app.band?.liveBPM, initial: true) { _, bpm in model?.bpm = bpm }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model?.status ?? .loading {
        case .loading:
            ProgressView()
                .controlSize(.large)
                .accessibilityLabel("Loading the session")
        case .missing:
            MissingSession(close: close)
        case .live:
            if let model { SessionLive(model: model, close: close) }
        case .finished:
            // Merged into another session from here, it shows that one.
            SummaryScreen(id: summaryID ?? id) { summaryID = $0 }
                .id(summaryID ?? id)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: close)
                    }
                }
        case .discarded:
            Color.clear.onAppear(perform: close)
        }
    }

    private func close() {
        #if os(macOS)
        dismissWindow(id: SessionPresentation.windowID, value: id)
        #else
        dismiss()
        #endif
    }

    #if DEBUG
    /// Debug builds only: DOMESTIQUE_DEBUG_BEGIN=1 starts the first of the
    /// server's workouts (or the one named by DOMESTIQUE_DEBUG_TEMPLATE)
    /// under this screen's id when it isn't on the device yet, so a headless
    /// simulator can open a live session from DOMESTIQUE_DEBUG_OPEN.
    private func debugBegin() async {
        let env = ProcessInfo.processInfo.environment
        guard env["DOMESTIQUE_DEBUG_BEGIN"] == "1", (try? await app.store.session(id: id)) == nil,
              let rows = try? await app.api.templates()
        else { return }
        let named = env["DOMESTIQUE_DEBUG_TEMPLATE"]
        guard let row = rows.first(where: { named == nil || $0.template.name == named }) else { return }
        _ = try? await SessionModel.begin(row.template, app: app, id: id)
    }
    #endif
}

/// The session isn't on this device: it was started on another phone.
private struct MissingSession: View {
    let close: () -> Void

    var body: some View {
        ScrollView {
            EmptyState(
                "This session isn't on this device.",
                message: "Sessions are logged on the phone that started them. Finished sessions are in Recent sessions on the Today screen."
            ) {
                Button("Close", action: close).buttonStyle(.standard)
            }
            .padding(.horizontal, Space.gutter)
            .padding(.top, Space.s7)
        }
    }
}

/// The session under way: the exercise, the set or rest, and the one
/// action, with End in the corner.
private struct SessionLive: View {
    let model: SessionModel
    let close: () -> Void
    @State private var ending = false
    /// The logged set whose steppers are open ("Fix"), and the slot whose
    /// next-set weight stepper is open ("Change weight"). Corrections are by
    /// exception: closed, rest is the clock, ±15 s and Start set.
    @State private var fixing: String?
    @State private var weighing: Int?

    var body: some View {
        if let w = model.w {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SessionSyncLine()
                    if let shown = w.shown, w.cursor.phase != .last {
                        ExerciseHeader(model: model, w: w, shown: shown)
                    }
                    SessionHero(model: model, w: w, weighing: $weighing)
                    sections(w)
                }
                .padding(.horizontal, Space.gutter)
                .padding(.bottom, Space.s5)
                .frame(maxWidth: SessionLayout.width, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ActionBar(model: model, w: w)
            }
            .toolbar { toolbar(w) }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheet(isPresented: $ending) {
                FinishDialog(model: model, close: close)
            }
            .sensoryFeedback(.success, trigger: model.setsLogged)
            .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: model.restOverCount)
            .background { SessionShortcuts(model: model, w: w, enabled: !ending) }
            .onChange(of: w.cursor.index) {
                weighing = nil
            }
            .onChange(of: w.cursor.lastSetID) {
                fixing = nil
            }
        }
    }

    @ViewBuilder private func sections(_ w: LiveWorkout) -> some View {
        if w.correctable, let last = w.lastSet {
            LoggedSet(model: model, w: w, last: last, fixing: $fixing)
        }
        if w.unended != nil, let ended = model.ended {
            // Ending is one tap: it can be taken back until the next set starts.
            VStack(alignment: .leading, spacing: 0) {
                Rule()
                HStack(spacing: Space.s3) {
                    Text("\(ended) \(Text("You can undo it until the next set starts.").foregroundStyle(.inkMuted))")
                        .font(.bodyText)
                        .foregroundStyle(.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Undo") { Task { await model.undoEndCircuit() } }
                        .buttonStyle(.standard)
                        .disabled(model.busy)
                        .keyboardShortcut("z", modifiers: .command)
                }
                .padding(.top, Space.s2)
            }
            .padding(.top, Space.s4)
        }
        if let another = w.roundsDone {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text("That was the last of \(Format.roundsText(another.rounds)) of \(w.circuitName(another)).")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                Button("Add round \(another.rounds + 1)") { Task { await model.addRound() } }
                    .buttonStyle(.standard)
                    .disabled(model.busy)
            }
            .padding(.top, Space.s5)
        }
        if w.cursor.phase == .rest, let slot = w.current {
            NextSet(model: model, w: w, slot: slot, weighing: $weighing)
        }
        if let failed = model.failed {
            Text(failed)
                .font(.smallText)
                .foregroundStyle(.dangerInk)
                .padding(.top, Space.s4)
        }
    }

    @ToolbarContentBuilder private func toolbar(_ w: LiveWorkout) -> some ToolbarContent {
        #if os(iOS)
        let leading = ToolbarItemPlacement.topBarLeading
        let trailing = ToolbarItemPlacement.topBarTrailing
        #else
        let leading = ToolbarItemPlacement.navigation
        let trailing = ToolbarItemPlacement.primaryAction
        #endif
        ToolbarItem(placement: leading) {
            Button { ending = true } label: {
                Label("End", systemImage: "xmark").labelStyle(.titleAndIcon)
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityHint(w.complete ? "Finish the session" : "Finish early or change the plan")
            .help(w.complete ? "Finish the session" : "Finish early or change the plan")
        }
        ToolbarItem(placement: .principal) {
            SessionClockTitle(model: model, name: w.session.session.name, startedAt: w.session.session.startedAt)
        }
        if let bpm = model.bpm {
            ToolbarItem(placement: trailing) {
                Label("\(bpm)", systemImage: "heart.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.monoBody)
                    .foregroundStyle(.ink)
                    .contentTransition(.numericText())
                    .accessibilityLabel("Heart rate \(bpm) beats a minute")
            }
        }
    }
}

enum SessionLayout {
    /// An iPad propped on the rack is read from two metres: wider than the
    /// phone column, still one column.
    static let width: CGFloat = 736
}

/// "Lower A · 12:34": the workout and how long it's been going.
private struct SessionClockTitle: View {
    let model: SessionModel
    let name: String
    let startedAt: Int64

    var body: some View {
        let elapsed = Double(model.now - startedAt) / 1000
        Text("\(name) · \(Format.clock(elapsed))")
            .font(.monoBody)
            .foregroundStyle(.inkMuted)
            .lineLimit(1)
            .accessibilityLabel("\(name), session time \(Format.duration(elapsed))")
    }
}

/// Quiet unless something is waiting: sets are safe on the phone either way.
private struct SessionSyncLine: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let s = app.sync
        if (s.pending > 0 && s.status != .syncing && s.status != .idle) || s.status == .auth {
            HStack(spacing: Space.s2) {
                Spacer(minLength: 0)
                Circle()
                    .strokeBorder(Color.inkMuted, lineWidth: 1.5)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(SyncStatusLine.text(s))
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }
            .frame(minHeight: Tap.min)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The current exercise: its name, its place, a capped AMRAP's clock, the
/// form cue, and the set ladder.
private struct ExerciseHeader: View {
    let model: SessionModel
    let w: LiveWorkout
    let shown: Slot
    @State private var cueOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            // Big enough to catch the change at a glance: in a circuit the
            // name is often all that differs from one set to the next.
            Text(shown.exercise.name)
                .font(.sans(32, relativeTo: .largeTitle, weight: .semibold))
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(w.posText)
                .font(.monoBody)
                .foregroundStyle(.inkMuted)
            if let cap = w.capClock, shown.circuit?.start == cap.circuit.start {
                CapClockRow(model: model, cap: cap)
            }
            if let notes = shown.exercise.notes, !notes.isEmpty {
                // The coach's cue, there when wanted, never over the numbers
                // mid-set: held (invisible, keeping its space) in a set, so
                // the plate doesn't jump when Start set is tapped.
                let held = w.cursor.phase == .active
                VStack(alignment: .leading, spacing: Space.s1) {
                    Button(cueOpen ? "Hide form cue" : "Form cue") { cueOpen.toggle() }
                        .buttonStyle(.quiet)
                        .padding(.leading, -Space.s2)
                    if cueOpen {
                        Text(notes)
                            .font(.smallText)
                            .foregroundStyle(.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(held ? 0 : 1)
                .disabled(held)
                .accessibilityHidden(held)
            }
            SetLadder(w: w, slots: w.ladderSlots, round: shown.circuit != nil)
                .padding(.top, Space.s3)
        }
        .padding(.top, Space.s4)
    }
}

/// A capped AMRAP races its clock: the time left, from its first set.
private struct CapClockRow: View {
    let model: SessionModel
    let cap: CapClock

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            if let deadline = cap.deadline {
                let left = Double(deadline - model.now) / 1000
                let up = left <= 0
                Text(up ? "Time" : "Time left").dataLabel(up ? Color.signalInk : Color.inkMuted)
                Text(Format.clock(max(0, left.rounded(.up))))
                    .font(.stat)
                    .foregroundStyle(up ? Color.signalInk : .ink)
                    .accessibilityLabel(up ? "Time is up" : "\(Int(left.rounded(.up))) seconds left")
                if up {
                    Text("finish this set").font(.monoSmall).foregroundStyle(.ink)
                }
            } else {
                Text("Time cap").dataLabel()
                Text(Format.clock(cap.circuit.cap)).font(.stat).foregroundStyle(.ink)
                Text("from the first set").font(.monoSmall).foregroundStyle(.inkMuted)
            }
        }
        .padding(.top, Space.s2)
        .accessibilityElement(children: .combine)
    }
}

/// A splits board: one equal column per set, or per exercise of the round.
private struct SetLadder: View {
    let w: LiveWorkout
    let slots: [Slot]
    let round: Bool

    var body: some View {
        HStack(spacing: Space.s1) {
            ForEach(slots, id: \.index) { s in
                rung(s)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(round ? "This round" : "Sets")
    }

    private func rung(_ s: Slot) -> some View {
        let st = w.rungState(s)
        let n = s.circuit.map { w.place($0, s.exerciseIndex) } ?? "\(s.setIndex + 1)"
        return VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.label)
            Text(w.rungText(s))
                .font(.monoSmall)
                .strikethrough(st == .skipped)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(st == .done || st == .current ? Color.ink : .inkMuted)
        .padding(.horizontal, round ? Space.s1 : Space.s2)
        .padding(.top, Space.s1)
        .padding(.bottom, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(st == .done ? Color.surface : .clear, in: .rect(cornerRadius: Radius.s))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.s)
                .strokeBorder(st == .current ? Color.ink : st == .done ? .lineStrong : .line, lineWidth: RuleWidth.hairline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.circuit != nil ? "\(n) \(s.exercise.name)" : "Set \(n)")
        .accessibilityValue(rungSpoken(s, st))
        .accessibilityAddTraits(st == .current ? .isSelected : [])
    }

    private func rungSpoken(_ s: Slot, _ st: RungState) -> String {
        switch st {
        case .skipped: return "skipped"
        case .done: return w.logged(s).map { "done, \(Format.setText($0.reps, $0.weightKg))" } ?? "done"
        case .current, .todo:
            let t = w.target(s)
            return "\(st == .current ? "now, " : "")\(Format.setText(t.reps, t.weightKg))"
        }
    }
}

/// The set or rest in the middle of the screen: the plate and target, the
/// set clock, the rest clock, or "All sets in."
private struct SessionHero: View {
    let model: SessionModel
    let w: LiveWorkout
    @Binding var weighing: Int?

    var body: some View {
        let c = w.cursor
        VStack(alignment: .leading, spacing: c.phase == .rest ? Space.s3 : Space.s5) {
            switch c.phase {
            case .ready:
                if let slot = w.current {
                    RacePlate(slot.setIndex + 1, of: w.total, unit: w.countsRounds ? .round : .set)
                    VStack(alignment: .leading, spacing: Space.s3) {
                        // Held empty, so the plate and target stay put when Start set is tapped.
                        InSetClock(model: model, startedAt: c.phaseStartedAt).hidden()
                        TargetBig(target: w.target(slot))
                    }
                    NextWeight(model: model, w: w, slot: slot, weighing: $weighing)
                    if slot.circuit?.amrap == true, w.betweenRounds, let e = w.endable {
                        // With no rest between rounds there's no rest screen to end an AMRAP from.
                        EndCircuitButton(model: model, w: w, e: e, prominent: true)
                    }
                }
            case .active:
                if let slot = w.current {
                    RacePlate(slot.setIndex + 1, of: w.total, active: true, unit: w.countsRounds ? .round : .set)
                    VStack(alignment: .leading, spacing: Space.s3) {
                        InSetClock(model: model, startedAt: c.phaseStartedAt)
                        TargetBig(target: w.target(slot))
                    }
                }
            case .rest:
                RestClock(model: model, w: w)
            case .last:
                VStack(alignment: .leading, spacing: Space.s3) {
                    Text("All sets in.")
                        .font(.numeral(48, relativeTo: .largeTitle, bold: true))
                        .textCase(.uppercase)
                        .foregroundStyle(.ink)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(w.amrapRounds, id: \.letter) { a in
                        let rounds = Text("\(a.rounds)").font(.stat)
                        let time = Text(Format.clock(a.seconds)).font(.stat)
                        Text("\(rounds) \(a.rounds == 1 ? "round" : "rounds") of Circuit \(a.letter) in \(time)")
                            .font(.lead)
                            .foregroundStyle(.ink)
                    }
                    Text("Check the last set, then finish. Heart rate attaches when your watch syncs.")
                        .font(.bodyText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Anchored at the top: the plate is a glance target and mustn't move
        // when the clock row or the Logged strip comes and goes.
        .padding(.top, c.phase == .rest ? Space.s4 : Space.s6)
        .padding(.bottom, c.phase == .rest ? Space.s3 : Space.s6)
    }
}

/// "● In set 0:23": how long the set's been going.
private struct InSetClock: View {
    let model: SessionModel
    let startedAt: Int64

    var body: some View {
        let s = max(0, Double(model.now - startedAt) / 1000)
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            HStack(spacing: Space.s2) {
                Circle().fill(Color.stop).frame(width: 8, height: 8).accessibilityHidden(true)
                Text("In set").dataLabel(Color.ink)
            }
            Text(Format.clock(s))
                .font(.target)
                .foregroundStyle(.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In set, \(Int(s)) seconds")
    }
}

/// The target, as big as the screen allows: reps × kg.
private struct TargetBig: View {
    let target: TargetSet

    var body: some View {
        HStack(alignment: .top, spacing: Space.s4) {
            figure("\(target.reps)", label: "Reps")
            Text("×")
                .font(.target)
                .foregroundStyle(.inkMuted)
                .padding(.top, Space.s3)
            figure(Format.weight(target.weightKg), label: target.weightKg == 0 ? "Bodyweight" : "Kg")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Target \(Format.setText(target.reps, target.weightKg))")
    }

    private func figure(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(value)
                .font(.numeral(96, relativeTo: .largeTitle, bold: true))
                .foregroundStyle(.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .contentTransition(.numericText())
            Text(label).dataLabel()
        }
    }
}

/// The weight for the set about to start, changeable before it does. It
/// carries to the rest of the exercise; the plan's weight stays the target.
struct NextWeight: View {
    let model: SessionModel
    let w: LiveWorkout
    let slot: Slot
    @Binding var weighing: Int?

    var body: some View {
        let target = w.target(slot)
        let open = weighing == slot.index
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s3) {
                Button(open ? "Done" : "Change weight") { weighing = open ? nil : slot.index }
                    .buttonStyle(.quiet)
                    .padding(.leading, -Space.s2)
                if target.weightKg != slot.target.weightKg {
                    Text("Planned \(slot.target.weightKg == 0 ? "bodyweight" : "\(Format.weight(slot.target.weightKg)) kg")")
                        .font(.label)
                        .foregroundStyle(.inkMuted)
                }
            }
            if open {
                ValueStepper(
                    "Next set weight", value: Format.weight(target.weightKg), unit: target.weightKg == 0 ? "Weight" : "kg",
                    canDecrease: target.weightKg > 0
                ) { d in
                    Task { await model.adjustNext(d) }
                }
                .frame(maxWidth: 320)
            }
        }
    }
}

/// End the circuit under way, in place: a full button where ending is how
/// an AMRAP stops, a quiet one elsewhere.
struct EndCircuitButton: View {
    let model: SessionModel
    let w: LiveWorkout
    let e: EndableCircuit
    let prominent: Bool

    var body: some View {
        let label = "End \(w.circuitName(e.circuit)) after \(Format.roundsText(e.rounds))"
        if prominent {
            Button { Task { await model.endCircuit() } } label: {
                Text(label).frame(maxWidth: .infinity, minHeight: Tap.workout)
            }
            .buttonStyle(.standard)
            .disabled(model.busy)
        } else {
            Button(label) { Task { await model.endCircuit() } }
                .buttonStyle(.quiet)
                .padding(.leading, -Space.s2)
                .disabled(model.busy)
        }
    }
}

/// The set just logged, in one line, with steppers to fix it.
private struct LoggedSet: View {
    let model: SessionModel
    let w: LiveWorkout
    let last: SetRecord
    @Binding var fixing: String?

    var body: some View {
        let open = fixing == last.id
        VStack(alignment: .leading, spacing: Space.s3) {
            Rule()
            HStack(alignment: .center, spacing: Space.s3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s3) { loggedText }
                    VStack(alignment: .leading, spacing: Space.s1) { loggedText }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(open ? "Done" : "Fix") { fixing = open ? nil : last.id }
                    .buttonStyle(.quiet)
                    .frame(minWidth: 80, minHeight: Tap.workout)
                    .accessibilityLabel(open ? "Done fixing" : "Fix the logged set")
            }
            if open {
                HStack(spacing: Space.s3) {
                    ValueStepper("Logged reps", value: "\(last.reps)", unit: "Reps", canDecrease: last.reps > 0) { d in
                        Task { await model.adjustLast(.reps, by: Double(d)) }
                    }
                    ValueStepper(
                        "Logged weight", value: Format.weight(last.weightKg), unit: last.weightKg == 0 ? "Weight" : "kg",
                        canDecrease: last.weightKg > 0
                    ) { d in
                        Task { await model.adjustLast(.weight, by: Double(d) * Weights.weightStep(last.weightKg, d)) }
                    }
                }
            }
            if let note {
                Text(note)
                    .font(.label)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, Space.s4)
    }

    @ViewBuilder private var loggedText: some View {
        Text("Logged").dataLabel()
        Text(Format.setText(last.reps, last.weightKg)).font(.figure).foregroundStyle(.ink)
        Text("\(last.exerciseName) · \(w.setWord(last.exerciseIndex, last.setIndex))")
            .font(.monoSmall)
            .foregroundStyle(.inkMuted)
    }

    /// "Target was 5 × 100 kg." once it differs, and whether the new weight carries.
    private var note: String? {
        guard last.reps != last.targetReps || last.weightKg != last.targetWeightKg else { return nil }
        let carries = last.weightKg != last.targetWeightKg && w.carries(last)
        return "Target was \(Format.setText(last.targetReps, last.targetWeightKg))\(carries ? ". New weight carries to the next sets." : ".")"
    }
}

/// Resting: what comes next, its weight, and the way to end a circuit
/// between rounds.
private struct NextSet: View {
    let model: SessionModel
    let w: LiveWorkout
    let slot: Slot
    @Binding var weighing: Int?

    var body: some View {
        let t = w.target(slot)
        let line = "\(w.unitWord) \(slot.setIndex + 1)\(w.ofTotal)"
        VStack(alignment: .leading, spacing: Space.s1) {
            if slot.circuit?.amrap == true, w.betweenRounds {
                // The AMRAP's score so far, where the call to go again is made.
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text("Rounds done").dataLabel()
                    Text("\(slot.setIndex)").font(.stat).foregroundStyle(.ink)
                }
                .accessibilityElement(children: .combine)
                .padding(.bottom, Space.s3)
            }
            Text("Next").dataLabel()
            if w.newExercise {
                Text(slot.exercise.name).font(.lead).foregroundStyle(.ink)
                Text("\(line) · \(Format.setText(t.reps, t.weightKg))")
                    .font(.monoBody)
                    .foregroundStyle(.inkMuted)
                if let cap = w.capClock, cap.deadline == nil, slot.circuit?.start == cap.circuit.start {
                    // Said before it starts: the clock runs from this set.
                    Text("Time cap \(Format.clock(cap.circuit.cap)) · the clock starts with this set")
                        .font(.monoSmall)
                        .foregroundStyle(.ink)
                }
            } else {
                Text("\(line) · \(Text(Format.setText(t.reps, t.weightKg)).font(.screenTitle))")
                    .font(.lead)
                    .foregroundStyle(.ink)
            }
            NextWeight(model: model, w: w, slot: slot, weighing: $weighing)
                .padding(.top, Space.s1)
            if w.betweenRounds, let e = w.endable {
                EndCircuitButton(model: model, w: w, e: e, prominent: e.circuit.amrap)
                    .padding(.top, Space.s3)
            }
        }
        .padding(.top, Space.s4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next set")
    }
}

/// The one action for the moment, at the bottom of the screen.
private struct ActionBar: View {
    let model: SessionModel
    let w: LiveWorkout

    var body: some View {
        Group {
            switch w.cursor.phase {
            case .ready:
                Button("Start set") { Task { await model.startSet() } }
                    .buttonStyle(.go)
            case .active:
                Button("Finish set") { Task { await model.finishSet() } }
                    .buttonStyle(.stop)
            case .rest:
                if let slot = w.current {
                    Button(w.newExercise ? "Start \(slot.exercise.name)" : "Start set \(slot.setIndex + 1)") {
                        Task { await model.startSet() }
                    }
                    .buttonStyle(.go)
                }
            case .last:
                Button("Finish session") { Task { await model.finish() } }
                    .buttonStyle(.primary)
            }
        }
        .disabled(model.busy)
        .padding(.horizontal, Space.gutter)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: SessionLayout.width)
        .frame(maxWidth: .infinity)
        .background(.bg)
        .overlay(alignment: .top) { Rule() }
    }
}

/// Keyboard control for an iPad on a stand or the Mac: Space starts and
/// finishes sets, the up and down arrows change the next set's weight, and
/// left and right take rest away or add it.
private struct SessionShortcuts: View {
    let model: SessionModel
    let w: LiveWorkout
    let enabled: Bool

    var body: some View {
        let phase = w.cursor.phase
        ZStack {
            Button("Start or finish the set") {
                Task {
                    switch phase {
                    case .ready, .rest: await model.startSet()
                    case .active: await model.finishSet()
                    case .last: break
                    }
                }
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(phase == .last || (phase == .rest && w.current == nil))
            Button("Heavier next set") { Task { await model.adjustNext(1) } }
                .keyboardShortcut(.upArrow, modifiers: [])
                .disabled(phase == .active || phase == .last)
            Button("Lighter next set") { Task { await model.adjustNext(-1) } }
                .keyboardShortcut(.downArrow, modifiers: [])
                .disabled(phase == .active || phase == .last)
            Button("15 seconds more rest") { Task { await model.addRest(15) } }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(phase != .rest)
            Button("15 seconds less rest") { Task { await model.addRest(-15) } }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(phase != .rest)
        }
        .disabled(!enabled || model.busy)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
