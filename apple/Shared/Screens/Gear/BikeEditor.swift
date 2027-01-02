import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Adds or edits a bike: its names, which rides it takes by default, the
/// distance it had before Domestique, and retiring or deleting it.
struct BikeEditor: View {
    /// What the sheet opens with; `isNew` for a bike not yet saved.
    struct Draft: Equatable {
        var id: String
        var isNew: Bool
        var name: String
        var aliases: String
        var defaultRide: Bool
        var defaultVirtual: Bool
        var startKm: String
        var retired: Bool

        /// A new bike. The first one is the default for every ride.
        static func new(name: String = "", first: Bool) -> Draft {
            Draft(id: GearLogic.newID("b_"), isNew: true, name: name, aliases: "", defaultRide: first,
                  defaultVirtual: first, startKm: "", retired: false)
        }

        init(id: String, isNew: Bool, name: String, aliases: String, defaultRide: Bool, defaultVirtual: Bool, startKm: String, retired: Bool) {
            self.id = id
            self.isNew = isNew
            self.name = name
            self.aliases = aliases
            self.defaultRide = defaultRide
            self.defaultVirtual = defaultVirtual
            self.startKm = startKm
            self.retired = retired
        }

        init(_ b: BikeView) {
            self.init(id: b.id, isNew: false, name: b.name, aliases: b.aliases.joined(separator: ", "),
                      defaultRide: b.defaultRide, defaultVirtual: b.defaultVirtual,
                      startKm: GearNumber.kmField(b.startDistanceM), retired: b.retired)
        }

        var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

        var bike: Bike? {
            guard let km = GearNumber.parse(startKm) else { return nil }
            return Bike(
                id: id, name: trimmedName,
                aliases: aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                // A retired bike is nobody's default.
                defaultRide: defaultRide && !retired, defaultVirtual: defaultVirtual && !retired,
                startDistanceM: km * 1000, retired: retired)
        }
    }

    let initial: Draft
    /// Saved or deleted: reload.
    let onDone: () async -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var saving = false
    @State private var error = ""
    @State private var confirmDelete = false

    init(_ initial: Draft, onDone: @escaping () async -> Void) {
        self.initial = initial
        self.onDone = onDone
        _draft = State(initialValue: initial)
    }

    private var nameProblem: String? {
        if draft.trimmedName.isEmpty { return nil }
        return draft.trimmedName.count > 60 ? "Keep the name to 60 characters." : nil
    }

    private var canSave: Bool {
        !draft.trimmedName.isEmpty && nameProblem == nil && draft.bike != nil && !saving
    }

    var body: some View {
        GearEditorChrome(
            title: draft.isNew ? "Add a bike" : "Edit \(initial.name)", saveTitle: "Save", canSave: canSave,
            dirty: draft != initial, saving: saving, error: error, save: save
        ) {
            Section {
                GearTextField(title: "Name", text: $draft.name, prompt: "Tarmac")
                GearTextField(title: "Other names", text: $draft.aliases, prompt: "Tarmac SL7", plain: true)
            } footer: {
                Text(nameProblem ?? "Other names: Strava's name for it, if different. Separate several with commas.")
                    .foregroundStyle(nameProblem == nil ? Color.inkMuted : .dangerInk)
            }
            .gearRow()

            Section {
                Toggle("Outdoor rides", isOn: $draft.defaultRide)
                Toggle("Indoor and virtual rides", isOn: $draft.defaultVirtual)
            } header: {
                Text("Default bike for")
            } footer: {
                Text(draft.retired ? "A retired bike isn't anyone's default." : "Rides without a bike from Strava go to the default.")
            }
            .disabled(draft.retired)
            .gearRow()

            Section {
                GearNumberField(title: "Starting distance", text: $draft.startKm, unit: "km")
            } footer: {
                if draft.bike == nil {
                    Text("Enter a distance in km.").foregroundStyle(.dangerInk)
                } else {
                    Text("What it had ridden before Domestique.")
                }
            }
            .gearRow()

            if !draft.isNew {
                Section {
                    Toggle("Retired", isOn: $draft.retired)
                } footer: {
                    Text("Retiring keeps the bike and its history, out of the way.")
                }
                .gearRow()

                Section {
                    Button("Delete bike", role: .destructive) { confirmDelete = true }
                        .disabled(saving)
                        .confirmationDialog(
                            "Delete \(initial.name.isEmpty ? "this bike" : initial.name) and its parts?",
                            isPresented: $confirmDelete, titleVisibility: .visible
                        ) {
                            Button("Delete", role: .destructive) { remove() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Retiring keeps the history; deleting removes it.")
                        }
                }
                .gearRow()
            }
        }
    }

    private func save() {
        guard canSave, let bike = draft.bike else { return }
        run { try await app.api.saveBike(bike) }
    }

    private func remove() {
        run { try await app.api.deleteBike(id: initial.id) }
    }

    private func run(_ write: @escaping @MainActor () async throws -> Void) {
        saving = true
        error = ""
        Task {
            do {
                try await write()
                dismiss()
                await onDone()
            } catch {
                self.error = GearText.saveError(error)
            }
            saving = false
        }
    }
}
