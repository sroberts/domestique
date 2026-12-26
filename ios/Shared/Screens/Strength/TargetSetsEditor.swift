import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The fields the editor can put the cursor in.
enum EditorFocus: Hashable {
    case name
    case text
    case exerciseName(Int)
    case reps(Int, Int)
    case weight(Int, Int)
    case notes(Int)

    init(_ f: DraftField) {
        switch f {
        case .name, .exercises: self = .name
        case .exerciseName(let e): self = .exerciseName(e)
        case .reps(let e, let s): self = .reps(e, s)
        case .weight(let e, let s): self = .weight(e, s)
        }
    }
}

/// An exercise's target sets: reps × kg, one row a set (a round, in a
/// circuit; the one target for every round, in an AMRAP).
struct TargetSetsEditor: View {
    @Binding var draft: WorkoutDraft
    let index: Int
    let errors: [DraftField: String]
    var focus: FocusState<EditorFocus?>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var repsWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var kgWidth: CGFloat = 88

    private var e: DraftExercise { draft.exercises[index] }
    private var inCircuit: Bool { draft.circuit(at: index) != nil }
    private var label: String { draft.label(index) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: Space.s2) {
                    Text(e.amrap ? "" : inCircuit ? "Rnd" : "Set").frame(width: 28, alignment: .leading)
                    Text("Reps").frame(width: repsWidth, alignment: .leading)
                    Text("").frame(width: 12)
                    Text("Kg").frame(width: kgWidth, alignment: .leading)
                }
                .dataLabel()
                .accessibilityHidden(true)
            }
            ForEach(Array(e.sets.enumerated()), id: \.element.id) { j, s in
                setRow(j, s)
            }
            if !inCircuit {
                Button {
                    WorkoutActions.say(draft.addSet(index))
                } label: {
                    Label("Add set", systemImage: "plus")
                }
                .buttonStyle(.standard)
                .accessibilityLabel("Add a set to \(label)")
            }
            if e.amrap {
                hint("The target for every round.")
            }
            if e.sets.count > 1, index == 0 {
                let unit = inCircuit ? "round" : "set"
                hint("While every \(unit) matches, editing \(unit) 1 changes them all.")
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.smallText).foregroundStyle(.inkMuted).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func setRow(_ j: Int, _ s: DraftSet) -> some View {
        let which = e.amrap ? "every round" : "\(inCircuit ? "round" : "set") \(j + 1)"
        let repsErr = errors[.reps(exercise: e.id, set: s.id)]
        let kgErr = errors[.weight(exercise: e.id, set: s.id)]
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2)) : AnyLayout(HStackLayout(spacing: Space.s2))
        VStack(alignment: .leading, spacing: Space.s1) {
            layout {
                Text(e.amrap ? "" : "\(j + 1)")
                    .font(.figure)
                    .foregroundStyle(.inkMuted)
                    .frame(width: typeSize.isAccessibilitySize ? nil : 28, alignment: .leading)
                    .accessibilityHidden(true)
                field(text(j, .reps), prompt: typeSize.isAccessibilitySize ? "Reps" : "", width: repsWidth, invalid: repsErr != nil)
                    .focused(focus, equals: .reps(e.id, s.id))
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .accessibilityLabel("\(label), \(which) reps")
                if !typeSize.isAccessibilitySize {
                    Text("×").foregroundStyle(.inkMuted).frame(width: 12).accessibilityHidden(true)
                }
                field(text(j, .weight), prompt: "BW", width: kgWidth, invalid: kgErr != nil)
                    .focused(focus, equals: .weight(e.id, s.id))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityLabel("\(label), \(which) weight in kg, empty for bodyweight")
                if !inCircuit {
                    Button {
                        WorkoutActions.say(draft.removeSet(index, set: j))
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: Tap.min, height: Tap.min)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.quiet)
                    .disabled(e.sets.count <= 1)
                    .accessibilityLabel("Remove set \(j + 1) of \(label)")
                }
            }
            let msg = [repsErr, kgErr].compactMap { $0 }.joined(separator: " ")
            if !msg.isEmpty { ErrorText(msg) }
        }
    }

    private func text(_ j: Int, _ f: WorkoutDraft.SetField) -> Binding<String> {
        let id = e.id
        return Binding(
            get: {
                guard let i = draft.index(of: id), draft.exercises[i].sets.indices.contains(j) else { return "" }
                return f == .reps ? draft.exercises[i].sets[j].reps : draft.exercises[i].sets[j].weight
            },
            set: { v in
                guard let i = draft.index(of: id) else { return }
                draft.setField(i, set: j, f, v)
            }
        )
    }

    private func field(_ text: Binding<String>, prompt: String, width: CGFloat, invalid: Bool) -> some View {
        TextField(prompt, text: text, prompt: Text(prompt).foregroundStyle(Color.inkMuted))
            .font(.figure)
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
            .textFieldStyle(.plain)
            .padding(.horizontal, Space.s2)
            .frame(width: typeSize.isAccessibilitySize ? nil : width, alignment: .leading)
            .frame(minHeight: Tap.min)
            .background(.surface, in: .rect(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(invalid ? Color.dangerInk : .lineStrong, lineWidth: RuleWidth.hairline))
    }
}

/// A field's error, under it.
struct ErrorText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.smallText)
            .foregroundStyle(.dangerInk)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The editor's text inputs: flat, a tape-line outline, red when wrong.
struct EditorFieldStyle: ViewModifier {
    var invalid = false

    func body(content: Content) -> some View {
        content
            .font(.bodyText)
            .textFieldStyle(.plain)
            .padding(.horizontal, Space.s3)
            .padding(.vertical, Space.s2)
            .frame(minHeight: Tap.min)
            .background(.surface, in: .rect(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(invalid ? Color.dangerInk : .lineStrong, lineWidth: RuleWidth.hairline))
    }
}

extension View {
    func editorField(invalid: Bool = false) -> some View {
        modifier(EditorFieldStyle(invalid: invalid))
    }
}
