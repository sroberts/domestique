import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Today's workout: its name, its shape and size, any easier version on
/// offer, and the sheet of lifts. Late in the evening the Start button sits
/// here rather than in the bottom bar.
struct PlanSection: View {
    let plan: Template
    let date: String
    let ease: EaseView?
    let eased: Bool
    let done: Bool
    let startInline: Bool
    let starting: Bool
    let change: () -> Void
    let start: () -> Void
    let changed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            SectionHead(plan.name, level: .title) {
                Button("Change", action: change)
                    .buttonStyle(.quiet)
                    .accessibilityLabel("Change today's workout")
            }
            Text("\(Templates.shapeText(plan.exercises)) · \(WorkoutPlan.sizeText(plan.exercises))")
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
            if (ease != nil || eased) && !done {
                EaseOffer(date: date, ease: ease, eased: eased, plan: plan.exercises, onChange: changed)
            }
            VStack(spacing: 0) {
                ForEach(Array(plan.exercises.enumerated()), id: \.offset) { _, ex in
                    ExerciseLine(ex: ex)
                    Rule()
                }
            }
            .overlay(alignment: .top) { Rule(strong: true) }
            if startInline {
                Button("Start \(plan.name)", action: start)
                    .buttonStyle(.standard)
                    .disabled(starting)
            }
        }
    }
}

/// One lift on the plan: "Back squat  4 sets  6 × 100 kg", then what changed
/// for today or the lift's notes.
private struct ExerciseLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let ex: Exercise

    var body: some View {
        let s = SetSummary(ex)
        VStack(alignment: .leading, spacing: Space.s1) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s1))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s3))
            layout {
                Text(ex.name)
                    .font(.bodyStrong)
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(s.count)
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    Text(s.load).font(.figure).foregroundStyle(.ink)
                    if !s.bodyweight { Text("kg").font(.label).foregroundStyle(.inkMuted) }
                }
            }
            if let change = ex.change, !change.isEmpty {
                Text(change.hasPrefix("Up") ? "▲ \(change)" : change)
                    .font(.smallText)
                    .foregroundStyle(change.hasPrefix("Up") ? Color.ink : .inkMuted)
            } else if let notes = ex.notes, !notes.isEmpty {
                Text(notes).font(.smallText).foregroundStyle(.inkMuted)
            }
        }
        .padding(.vertical, Space.s3)
        .accessibilityElement(children: .combine)
    }
}

/// "3 sets" and "10 × 12": reps × kg, the way the session writes a set.
struct SetSummary {
    let count: String
    let load: String
    let bodyweight: Bool

    init(_ ex: Exercise) {
        let sets = ex.sets
        let kgs = sets.map(\.weightKg)
        bodyweight = kgs.allSatisfy { $0 == 0 }
        // An AMRAP exercise's one set is the target for every round.
        count = ex.circuit != nil && ex.amrap == true ? "each round" : "\(sets.count) \(sets.count == 1 ? "set" : "sets")"
        let reps = Self.range(sets.map { Double($0.reps) }) { "\(Int($0))" }
        load = "\(reps) × \(bodyweight ? "BW" : Self.range(kgs, Format.weight))"
    }

    private static func range(_ xs: [Double], _ f: (Double) -> String) -> String {
        guard let lo = xs.min(), let hi = xs.max() else { return "" }
        return lo == hi ? f(lo) : "\(f(lo))–\(f(hi))"
    }
}

/// Nothing planned today: rest, or a way to plan something.
struct EmptyPlanSection: View {
    let chooseWorkout: () -> Void
    let planRide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("Nothing planned today")
                .font(.screenTitle)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Rest, or pick a workout or a ride for today.")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
            FlowLayout(spacing: Space.s2) {
                Button("Choose a workout", action: chooseWorkout).buttonStyle(.standard)
                Button("Plan a ride", action: planRide).buttonStyle(.standard)
            }
        }
    }
}

/// A section's heading with its one link on the right.
struct SectionHead<Trailing: View>: View {
    enum Level { case title, section }

    let title: String
    let level: Level
    let trailing: Trailing

    init(_ title: String, level: Level = .section, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.level = level
        self.trailing = trailing()
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Side by side; at accessibility sizes the trailing control goes under
    /// the title, which a narrow column would otherwise break mid-word.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s3))
        layout {
            Text(title)
                .font(level == .title ? .screenTitle : .lead)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            trailing
        }
    }
}

extension SectionHead where Trailing == EmptyView {
    init(_ title: String, level: Level = .section) {
        self.init(title, level: level) { EmptyView() }
    }
}
