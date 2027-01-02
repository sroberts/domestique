import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// A circuit's head, above its first exercise: AMRAP or a set number of
/// rounds, the time cap, and the rest between rounds. The choice comes
/// before the controls it changes.
struct CircuitEditor: View {
    @Binding var draft: WorkoutDraft
    let circuit: DraftCircuit

    private var first: DraftExercise { draft.exercises[circuit.start] }
    private var last: DraftExercise { draft.exercises[circuit.end - 1] }

    var body: some View {
        let rounds = first.sets.count
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Circuit \(circuit.letter)")
                    .font(.lead)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(sub)
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("As many rounds as possible (AMRAP)", isOn: Binding(
                get: { first.amrap },
                set: { on in WorkoutActions.say(draft.setAmrap(circuit, on)) }
            ))
            .font(.bodyText)
            .foregroundStyle(.ink)
            .tint(.signalFill)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Space.s3) { steppers(rounds) }
                VStack(alignment: .leading, spacing: Space.s3) { steppers(rounds) }
            }
        }
        .padding(Space.s3)
        .background(Color.roundBand, in: .rect(cornerRadius: Radius.m))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(groupLabel(rounds))
    }

    private var sub: String {
        let cap = first.cap
        let tail = first.amrap ? (cap > 0 ? ", as many as you can in \(cap / 60) min" : ", until you end it") : ""
        return "\(circuit.count) exercises, one set of each per round\(tail)"
    }

    private func groupLabel(_ rounds: Int) -> String {
        let what = first.amrap
            ? "as many rounds as possible\(first.cap > 0 ? " in \(first.cap / 60) minutes" : "")"
            : Format.roundsText(rounds)
        return "Circuit \(circuit.letter), \(circuit.count) exercises, \(what)"
    }

    @ViewBuilder private func steppers(_ rounds: Int) -> some View {
        if first.amrap {
            // Takes the Rounds stepper's place: an AMRAP runs to its cap, or until it's ended.
            ValueStepper(
                "Time cap, minutes", value: first.cap > 0 ? "\(first.cap / 60)" : "None", unit: "Time cap, min",
                canDecrease: first.cap > 0, canIncrease: first.cap < (WorkoutDraft.caps.last ?? 0) * 60
            ) { d in WorkoutActions.say(draft.stepCap(circuit, d)) }
        } else {
            ValueStepper("Rounds", value: "\(rounds)", canDecrease: rounds > 1, canIncrease: rounds < Rounds.maxRounds) { d in
                WorkoutActions.say(draft.setRounds(circuit, rounds + d))
            }
        }
        // One round has nothing between rounds to rest; an AMRAP always has more.
        if rounds > 1 || first.amrap {
            ValueStepper("Rest between rounds, seconds", value: "\(last.rest)", unit: "Rest between rounds, s", canDecrease: last.rest > 0,
                         canIncrease: last.rest < WorkoutDraft.maxRest) { d in
                draft.stepRest(circuit.end - 1, d)
            }
        }
    }
}
