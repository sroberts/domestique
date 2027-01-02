import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Drilled into from End: only the plan changes, and the way back.
struct ChangePlanSheet: View {
    let model: SessionModel
    /// Closes the whole End sheet once a change is made.
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                Text("Change the plan")
                    .font(.screenTitle)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                if let w = model.w {
                    ForEach(w.planChanges, id: \.self) { change in
                        PlanChangeButton(model: model, w: w, change: change, done: done)
                    }
                }
            }
            .padding(.horizontal, Space.gutter)
            .padding(.vertical, Space.s5)
        }
        .background(.layer)
        .navigationTitle("Change the plan")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// One change to the plan: end the circuit under way, or skip (in an AMRAP,
/// drop) what's left of the current exercise.
struct PlanChangeButton: View {
    let model: SessionModel
    let w: LiveWorkout
    let change: PlanChange
    let done: () -> Void

    var body: some View {
        Button {
            done()
            Task {
                switch change {
                case .endCircuit: await model.endCircuit()
                case .skipExercise: await model.skipExercise()
                }
            }
        } label: {
            Text(title)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: Tap.workout)
        }
        .buttonStyle(.standard)
        .disabled(model.busy)
    }

    private var title: String {
        switch change {
        case .endCircuit:
            guard let e = w.endable else { return "End the circuit" }
            return "End \(w.circuitName(e.circuit)) after \(Format.roundsText(e.rounds))"
        case .skipExercise:
            guard let slot = w.current else { return "Skip this exercise" }
            return slot.circuit?.amrap == true ? "Drop \(slot.exercise.name) from the rounds" : "Skip the rest of \(slot.exercise.name)"
        }
    }
}
