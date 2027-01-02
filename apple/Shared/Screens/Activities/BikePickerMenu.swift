import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The bike a ride was on, and how that was decided, with a menu to change
/// it (BikePicker.svelte). Picking saves straight away. Offline, the row
/// isn't shown: it has nothing it could change.
struct BikePickerMenu: View {
    let activityID: String
    let api: APIClient

    @Environment(Navigator.self) private var nav
    @State private var bike: ActivityBike?
    @State private var saving = false
    @State private var message: String?

    /// The menu's value: automatic, a bike, or none of mine.
    enum Choice: Hashable {
        case auto
        case bike(String)
        case none
    }

    var body: some View {
        // A stack, not a Group: with nothing in it yet, a Group has no view
        // to hang the task on, and the load is cancelled as it starts.
        VStack(alignment: .leading, spacing: 0) {
            if let bike {
                VStack(alignment: .leading, spacing: Space.s1) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                            current(bike)
                            Spacer(minLength: Space.s2)
                            change(bike)
                        }
                        VStack(alignment: .leading, spacing: Space.s2) {
                            current(bike)
                            change(bike)
                        }
                    }
                    .frame(minHeight: Tap.min)
                    if let message {
                        Text(message).font(.smallText).foregroundStyle(.dangerInk)
                    }
                    Rule()
                }
            }
        }
        .task(id: activityID) { bike = try? await api.activityBike(id: activityID) }
    }

    private static func why(_ how: BikeHow) -> String {
        switch how {
        case .manual: "chosen by you"
        case .strava: "from Strava"
        case .default: "default bike"
        default: ""
        }
    }

    @ViewBuilder private func current(_ b: ActivityBike) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Text("Bike").dataLabel()
            if let chosen = b.bike {
                let why = Self.why(b.how)
                (Text(chosen.name).font(.bodyStrong).foregroundStyle(.ink)
                    + Text(why.isEmpty ? "" : " · \(why)").font(.smallText).foregroundStyle(.inkMuted))
            } else if b.bikes.isEmpty {
                Text("No bikes yet.").font(.smallText).foregroundStyle(.inkMuted)
                Button("Add one in Gear") { nav.open(.gear) }
                    .buttonStyle(.plain)
                    .font(.smallStrong)
                    .foregroundStyle(.ink)
                    .underline()
            } else if b.how == .none, let gear = b.stravaGear, !gear.isEmpty {
                Text("“\(gear)” on Strava, which isn't one of your bikes").font(.smallText).foregroundStyle(.inkMuted)
            } else {
                Text("None").font(.smallText).foregroundStyle(.inkMuted)
            }
        }
    }

    @ViewBuilder private func change(_ b: ActivityBike) -> some View {
        if !b.bikes.isEmpty {
            Menu {
                Picker("Bike for this ride", selection: Binding(get: { choice(b) }, set: { pick($0) })) {
                    Text(b.stravaGear.map { "Automatic (Strava: \($0))" } ?? "Automatic (default bike)").tag(Choice.auto)
                    ForEach(b.bikes) { x in
                        Text(x.retired ? "\(x.name) (retired)" : x.name).tag(Choice.bike(x.id))
                    }
                    Text("None of my bikes").tag(Choice.none)
                }
                .pickerStyle(.inline)
            } label: {
                if saving {
                    Label { Text("Saving…") } icon: { ProgressView().controlSize(.small) }
                } else {
                    Text("Change")
                }
            }
            .menuStyle(.button)
            .buttonStyle(.quiet)
            .fixedSize()
            .disabled(saving)
            .accessibilityLabel("Change bike")
        }
    }

    private func choice(_ b: ActivityBike) -> Choice {
        guard b.how == .manual else { return .auto }
        return b.bike.map { .bike($0.id) } ?? .none
    }

    private func pick(_ c: Choice) {
        guard let b = bike, c != choice(b) else { return }
        saving = true
        message = nil
        Task {
            defer { saving = false }
            do {
                switch c {
                case .auto: try await api.resetActivityBike(id: activityID)
                case .bike(let id): try await api.setActivityBike(id: activityID, bikeID: id)
                case .none: try await api.setActivityBike(id: activityID, bikeID: nil)
                }
                bike = try await api.activityBike(id: activityID)
            } catch {
                message = switch error as? APIError {
                case .auth, .notConfigured: "Sign in again to change it."
                case .offline: "Couldn't save: no connection."
                case .http(_, let m, _) where !m.isEmpty: "Couldn't save: \(m)"
                default: "Couldn't save. Try again."
                }
            }
        }
    }
}
