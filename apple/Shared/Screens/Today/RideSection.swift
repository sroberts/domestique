import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Today's planned ride: what it is, then how it came out once ridden, or
/// how to ride it easier on a hold-back morning.
struct RideSection: View {
    let ride: RideView
    let change: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            SectionHead(ride.name, level: .title) {
                Button("Change", action: change)
                    .buttonStyle(.quiet)
                    .accessibilityLabel("Change today's ride")
            }
            HStack(spacing: Space.s2) {
                SportTag(sport: "ride")
                Text(Rides.rideMeta(ride.plan)).font(.monoSmall).foregroundStyle(.inkMuted)
            }
            if let done = ride.done {
                NavigationLink(value: Route.activity(id: done.id)) {
                    HStack(spacing: Space.s2) {
                        Image(systemName: "checkmark").font(.smallStrong).foregroundStyle(.go)
                        Text(doneText(done)).font(.bodyStrong).foregroundStyle(.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.smallStrong).foregroundStyle(.inkMuted)
                    }
                    .frame(minHeight: Tap.min)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .rowHover()
                if let check = ride.check {
                    Text(check.line).font(.smallText).foregroundStyle(.ink)
                }
            } else if let ease = ride.ease {
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(ease.reason).font(.bodyText).foregroundStyle(.ink)
                    let easier = RidePlan(
                        date: ride.date, name: ride.name, kind: ride.kind, durationMin: ease.durationMin, tss: ease.tss ?? 0,
                        intensity: ease.intensity
                    )
                    Text("Easier: \(Rides.rideMeta(easier, withKind: false))").font(.monoSmall).foregroundStyle(.ink)
                }
            }
            if !ride.notes.isEmpty {
                Text(ride.notes).font(.bodyText).foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func doneText(_ d: ActivityRow) -> String {
        var s = "Done: \(d.name.isEmpty ? "Ride" : d.name) · \(Format.duration(d.movingS != 0 ? d.movingS : d.elapsedS))"
        if d.tss > 0 { s += " · \(Int(Format.jsRound(d.tss))) TSS" }
        return s
    }
}

/// The rides planned after today, each a tap from the sheet that changes it.
struct UpcomingRides: View {
    let rides: [RidePlan]
    let plan: () -> Void
    let open: (RidePlan) -> Void
    let remove: (RidePlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            SectionHead("Rides coming up") {
                Button("Plan a ride", action: plan).buttonStyle(.quiet)
            }
            VStack(spacing: 0) {
                ForEach(rides, id: \.date) { p in
                    Button { open(p) } label: { row(p) }
                        .buttonStyle(.plain)
                        .rowHover()
                        .accessibilityLabel("\(p.name) on \(Format.day(Rides.dateMs(p.date))), \(p.kind == .indoor ? "indoor" : "outdoor"), \(Rides.minutesText(p.durationMin))")
                        .accessibilityHint("Opens the ride to change it.")
                        .contextMenu {
                            Button("Change", systemImage: "pencil") { open(p) }
                            Button("Remove from the plan", systemImage: "trash", role: .destructive) { remove(p) }
                        }
                    Rule()
                }
            }
            .overlay(alignment: .top) { Rule(strong: true) }
        }
    }

    private func row(_ p: RidePlan) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(Format.day(Rides.dateMs(p.date))).font(.monoSmall).foregroundStyle(.inkMuted)
                    .frame(minWidth: 84, alignment: .leading)
                Text(p.name).font(.bodyText).foregroundStyle(.ink).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(p.kind == .indoor ? "In" : "Out") · \(Rides.minutesText(p.durationMin))")
                    .font(.monoSmall).foregroundStyle(.inkMuted)
            }
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(p.name).font(.bodyText).foregroundStyle(.ink)
                Text("\(Format.day(Rides.dateMs(p.date))) · \(p.kind == .indoor ? "In" : "Out") · \(Rides.minutesText(p.durationMin))")
                    .font(.monoSmall).foregroundStyle(.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Space.s2)
        .frame(minHeight: Tap.min)
        .contentShape(.rect)
    }
}
