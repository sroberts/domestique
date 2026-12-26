import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One exercise in the editor: a one-line summary until it's opened, then
/// its name, sets, rest and notes. A circuit's head sits above its first
/// exercise, and the link to the next exercise below.
struct ExerciseEditorRow: View {
    @Binding var draft: WorkoutDraft
    let id: Int
    let isOpen: Bool
    /// Rows are being dragged into a new order: summaries only.
    let reordering: Bool
    let errors: [DraftField: String]
    let suggestions: [ExerciseSuggestion]
    var focus: FocusState<EditorFocus?>.Binding
    let onOpen: () -> Void
    let onClose: () -> Void
    let onRemove: () -> Void

    var body: some View {
        if let i = draft.index(of: id) {
            content(i)
        }
    }

    @ViewBuilder private func content(_ i: Int) -> some View {
        let g = draft.circuit(at: i)
        VStack(alignment: .leading, spacing: Space.s3) {
            if let g, g.start == i, !reordering {
                CircuitEditor(draft: $draft, circuit: g)
            }
            if isOpen && !reordering {
                expanded(i)
            } else {
                collapsed(i)
            }
            if i < draft.exercises.count - 1, !reordering {
                join(i)
            }
        }
        .padding(.vertical, Space.s2)
        .padding(.leading, g != nil ? Space.s3 : 0)
        .overlay(alignment: .leading) {
            // A circuit's exercises hang off one rule.
            if g != nil {
                Rectangle().fill(Color.lineStrong).frame(width: 2).accessibilityHidden(true)
            }
        }
        .accessibilityActions {
            if draft.canMove(i, -1) {
                Button(moveLabel(i, -1)) { move(i, -1) }
            }
            if draft.canMove(i, 1) {
                Button(moveLabel(i, 1)) { move(i, 1) }
            }
        }
    }

    // MARK: - Closed

    private func collapsed(_ i: Int) -> some View {
        let e = draft.exercises[i]
        let bad = WorkoutDraft.hasError(e.id, in: errors)
        return Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(draft.position(i))
                    .font(.figure)
                    .foregroundStyle(.inkMuted)
                    .frame(minWidth: 32, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(draft.label(i)).font(.bodyStrong).foregroundStyle(.ink)
                    Text(draft.summary(i)).font(.monoSmall).foregroundStyle(.inkMuted)
                    let notes = e.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !notes.isEmpty {
                        Text(notes).font(.smallText).foregroundStyle(.inkMuted).lineLimit(2)
                    }
                    if bad {
                        Text("Needs fixing before saving").font(.smallStrong).foregroundStyle(.dangerInk)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !reordering {
                    Image(systemName: "chevron.down")
                        .foregroundStyle(.inkMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, Space.s2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(reordering)
        .accessibilityLabel("Edit \(draft.label(i)), \(draft.position(i))")
        .accessibilityValue([draft.summary(i), bad ? "Needs fixing before saving" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .contextMenu {
            Button("Edit", systemImage: "pencil", action: onOpen)
            moveButtons(i)
            linkButton(i)
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
        }
    }

    // MARK: - Open

    @ViewBuilder private func expanded(_ i: Int) -> some View {
        let e = draft.exercises[i]
        let g = draft.circuit(at: i)
        let nameErr = errors[.exerciseName(e.id)]
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(draft.position(i))
                    .font(.figure)
                    .foregroundStyle(.inkMuted)
                    .frame(minWidth: 32, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.s1) {
                    TextField("Exercise name", text: nameBinding, prompt: Text("Exercise name").foregroundStyle(Color.inkMuted))
                        .editorField(invalid: nameErr != nil)
                        .focused(focus, equals: .exerciseName(e.id))
                        .submitLabel(.next)
                        #if os(iOS)
                        .textInputAutocapitalization(.sentences)
                        #endif
                        .accessibilityLabel("Exercise \(i + 1) name")
                    if let nameErr { ErrorText(nameErr) }
                    if focus.wrappedValue == .exerciseName(e.id) {
                        ExercisePicker(typed: e.name, suggestions: suggestions) { s in
                            guard let k = draft.index(of: id) else { return }
                            draft.exercises[k].name = s.name
                            WorkoutActions.say(draft.pickName(k, from: suggestions))
                        }
                    }
                }
            }

            TargetSetsEditor(draft: $draft, index: i, errors: errors, focus: focus)

            rest(i, e, g)

            VStack(alignment: .leading, spacing: Space.s1) {
                (Text("Notes ") + Text("(optional)").foregroundStyle(.inkMuted))
                    .font(.smallStrong)
                    .foregroundStyle(.ink)
                TextField("Notes", text: notesBinding, axis: .vertical)
                    .lineLimit(1...6)
                    .editorField()
                    .focused(focus, equals: .notes(e.id))
                    .accessibilityLabel("Notes for \(draft.label(i)), optional")
            }

            tools(i)
        }
    }

    @ViewBuilder private func rest(_ i: Int, _ e: DraftExercise, _ g: DraftCircuit?) -> some View {
        if let g, g.end - 1 == i {
            // The last exercise's rest is the circuit's: set in its head.
            if e.sets.count > 1 {
                Text("Then \(e.rest > 0 ? "\(WorkoutDraft.restText(e.rest)) rest before" : "straight on to") the next round.")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            }
        } else if g != nil, e.rest == 0 {
            // No rest is the usual inside a circuit: offer it, don't show a stepper at 0.
            Button {
                if let k = draft.index(of: id) { draft.exercises[k].rest = 30 }
            } label: {
                Label("Add rest after", systemImage: "plus")
            }
            .buttonStyle(.quiet)
            .accessibilityLabel("Add rest after \(draft.label(i))")
        } else {
            ValueStepper(g == nil ? "Rest seconds" : "Rest after, seconds", value: "\(e.rest)", unit: g == nil ? "Rest, s" : "Rest after, s",
                         canDecrease: e.rest > 0, canIncrease: e.rest < WorkoutDraft.maxRest) { d in
                if let k = draft.index(of: id) { draft.stepRest(k, d) }
            }
            .frame(maxWidth: 280)
        }
    }

    private func tools(_ i: Int) -> some View {
        let g = draft.circuit(at: i)
        let label = draft.label(i)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s2) { toolButtons(i, g, label) }
            VStack(alignment: .leading, spacing: Space.s2) { toolButtons(i, g, label) }
        }
    }

    @ViewBuilder private func toolButtons(_ i: Int, _ g: DraftCircuit?, _ label: String) -> some View {
        Button { move(i, -1) } label: { Label("Up", systemImage: "arrow.up") }
            .buttonStyle(.quiet)
            .disabled(!draft.canMove(i, -1))
            .accessibilityLabel(moveLabel(i, -1))
        Button { move(i, 1) } label: { Label("Down", systemImage: "arrow.down") }
            .buttonStyle(.quiet)
            .disabled(!draft.canMove(i, 1))
            .accessibilityLabel(moveLabel(i, 1))
        Button("Remove", action: onRemove)
            .buttonStyle(.quiet)
            .accessibilityLabel("Remove \(label)")
        Spacer(minLength: 0)
        Button("Done", action: onClose)
            .buttonStyle(.standard)
            .accessibilityLabel("Done with \(label)")
    }

    private func join(_ i: Int) -> some View {
        HStack {
            linkButton(i).buttonStyle(.quiet)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func linkButton(_ i: Int) -> some View {
        if i < draft.exercises.count - 1 {
            let next = draft.label(i + 1)
            if draft.linked(i) {
                Button {
                    WorkoutActions.say(draft.unlink(i))
                } label: {
                    Label("Unlink", systemImage: "scissors")
                }
                .accessibilityLabel("Unlink \(draft.label(i)) from \(next), splitting circuit \(draft.circuit(at: i)?.letter ?? "")")
            } else {
                Button {
                    WorkoutActions.say(draft.linkNext(i))
                } label: {
                    Label("Link with next", systemImage: "link")
                }
                .accessibilityLabel("Link \(draft.label(i)) with \(next) as a circuit")
            }
        }
    }

    @ViewBuilder private func moveButtons(_ i: Int) -> some View {
        Button(moveLabel(i, -1), systemImage: "arrow.up") { move(i, -1) }
            .disabled(!draft.canMove(i, -1))
        Button(moveLabel(i, 1), systemImage: "arrow.down") { move(i, 1) }
            .disabled(!draft.canMove(i, 1))
    }

    private func moveLabel(_ i: Int, _ dir: Int) -> String {
        let label = draft.label(i)
        if let g = draft.circuit(at: i), dir < 0 ? g.start == i : g.end - 1 == i {
            return "Move \(label) \(dir < 0 ? "up" : "down"), out of circuit \(g.letter)"
        }
        return "Move \(label) \(dir < 0 ? "up" : "down")"
    }

    private func move(_ i: Int, _ dir: Int) {
        WorkoutActions.say(draft.move(i, dir))
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { draft.index(of: id).map { draft.exercises[$0].name } ?? "" },
            set: { v in if let k = draft.index(of: id) { draft.exercises[k].name = v } }
        )
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: { draft.index(of: id).map { draft.exercises[$0].notes } ?? "" },
            set: { v in if let k = draft.index(of: id) { draft.exercises[k].notes = v } }
        )
    }
}
