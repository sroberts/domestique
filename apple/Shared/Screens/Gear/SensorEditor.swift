import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Adds or edits a sensor whose battery is tracked by hours of use: a
/// chest strap, usually.
struct SensorEditor: View {
    struct Draft: Equatable {
        var id: String
        var isNew: Bool
        var kind: SensorKind
        var name: String
        var match: String
        var batteryDate: Date
        var lifeH: String
        var retired: Bool

        static func new() -> Draft {
            Draft(id: GearLogic.newID("s_"), isNew: true, kind: .hrStrap, name: "Chest strap", match: "",
                  batteryDate: .now, lifeH: "400", retired: false)
        }

        static func edit(_ s: SensorView) -> Draft {
            Draft(id: s.id, isNew: false, kind: s.kind, name: s.name, match: s.deviceMatch,
                  batteryDate: GearDate.date(s.batteryAt), lifeH: GearNumber.field(s.batteryLifeH), retired: s.retired)
        }

        var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

        /// Hours the battery lasts; at least one, and it has to be given.
        var life: Double? {
            guard !lifeH.trimmingCharacters(in: .whitespaces).isEmpty, let h = GearNumber.parse(lifeH) else { return nil }
            return max(1, h)
        }

        var sensor: Sensor? {
            guard let life else { return nil }
            return Sensor(id: id, name: trimmedName, kind: kind, deviceMatch: match.trimmingCharacters(in: .whitespacesAndNewlines),
                          batteryAt: GearDate.ms(batteryDate), batteryLifeH: life, retired: retired)
        }
    }

    let initial: Draft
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

    private var canSave: Bool {
        !draft.trimmedName.isEmpty && draft.trimmedName.count <= 60 && draft.sensor != nil && !saving
    }

    var body: some View {
        GearEditorChrome(
            title: draft.isNew ? "Add a sensor" : "Edit \(initial.name)", saveTitle: "Save", canSave: canSave,
            dirty: draft != initial, saving: saving, error: error, save: save
        ) {
            Section {
                GearTextField(title: "Name", text: $draft.name, prompt: "Chest strap")
            } footer: {
                if draft.trimmedName.count > 60 { Text("Keep the name to 60 characters.").foregroundStyle(.dangerInk) }
            }
            .gearRow()

            Section {
                DatePicker("Battery changed", selection: $draft.batteryDate, in: ...Date.now, displayedComponents: .date)
                GearNumberField(title: "Battery lasts", text: $draft.lifeH, unit: "h", prompt: "400", step: 50)
            } footer: {
                if draft.life == nil { Text("Enter the battery's life in hours.").foregroundStyle(.dangerInk) }
            }
            .gearRow()

            Section {
                GearTextField(title: "Only rides recorded by", text: $draft.match, prompt: "ELEMNT", plain: true)
            } footer: {
                Text("Optional. Part of a device name, or wahoo, garmin, zwift. Blank counts every activity with chest-strap heart rate.")
            }
            .gearRow()

            if !draft.isNew {
                Section {
                    Toggle("Retired", isOn: $draft.retired)
                }
                .gearRow()

                Section {
                    Button("Delete sensor", role: .destructive) { confirmDelete = true }
                        .disabled(saving)
                        .confirmationDialog(
                            "Delete \(initial.name.isEmpty ? "this sensor" : initial.name)?",
                            isPresented: $confirmDelete, titleVisibility: .visible
                        ) {
                            Button("Delete", role: .destructive) { remove() }
                            Button("Cancel", role: .cancel) {}
                        }
                }
                .gearRow()
            }
        }
    }

    private func save() {
        guard canSave, let s = draft.sensor else { return }
        run { try await app.api.saveSensor(s) }
    }

    private func remove() {
        run { try await app.api.deleteSensor(id: initial.id) }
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
