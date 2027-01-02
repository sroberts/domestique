import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Adds a part to a bike or edits one: what it is, when it went on, when
/// it's due. A fitted part can also be replaced or taken off from here.
struct ComponentEditor: View {
    struct Draft: Equatable {
        var id: String
        var isNew: Bool
        var bikeID: String
        var bikeName: String
        var kind: ComponentKind
        var name: String
        var installed: Date
        var replaceKm: String
        var startKm: String
        var removedAt: Int64?
        var replacedBy: String?

        /// A new part, due at the kind's usual distance.
        static func new(bike: BikeView, kind: ComponentKind = .chain) -> Draft {
            Draft(id: GearLogic.newID("c_"), isNew: true, bikeID: bike.id, bikeName: bike.name, kind: kind, name: "",
                  installed: .now, replaceKm: lifeKm(kind), startKm: "", removedAt: nil, replacedBy: nil)
        }

        static func edit(_ c: ComponentView, on bike: BikeView) -> Draft {
            Draft(id: c.id, isNew: false, bikeID: bike.id, bikeName: bike.name, kind: c.kind, name: c.name,
                  installed: GearDate.date(c.installedAt), replaceKm: GearNumber.kmField(c.replaceAtM),
                  startKm: GearNumber.kmField(c.startDistanceM), removedAt: c.removedAt, replacedBy: c.replacedBy)
        }

        static func lifeKm(_ kind: ComponentKind) -> String {
            let km = GearLogic.kindLifeKm[kind] ?? 0
            return km > 0 ? String(km) : ""
        }

        /// The part as PUT, or nil while a distance doesn't read.
        func component(removedAt: Int64? = nil) -> Component? {
            guard let replace = GearNumber.parse(replaceKm), let start = GearNumber.parse(startKm) else { return nil }
            return Component(
                id: id, bikeID: bikeID, kind: kind, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                installedAt: GearDate.ms(installed), removedAt: removedAt ?? self.removedAt,
                replaceAtM: replace * 1000, startDistanceM: start * 1000, replacedBy: replacedBy)
        }
    }

    let initial: Draft
    let onDone: () async -> Void
    /// "Replace with a new one": the screen swaps this sheet for the replace one.
    let onReplace: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var saving = false
    @State private var error = ""
    @State private var confirmDelete = false

    init(_ initial: Draft, onDone: @escaping () async -> Void, onReplace: @escaping () -> Void = {}) {
        self.initial = initial
        self.onDone = onDone
        self.onReplace = onReplace
        _draft = State(initialValue: initial)
    }

    private var title: String {
        draft.isNew ? "Add a part to \(draft.bikeName)" : "\(GearText.kind(initial.kind)) on \(draft.bikeName)"
    }

    private var namePrompt: String {
        switch draft.kind {
        case .tyres: "GP5000 28 mm"
        case .chain: "KMC X11"
        default: "Optional"
        }
    }

    private var canSave: Bool { draft.component() != nil && !saving }

    var body: some View {
        GearEditorChrome(
            title: title, saveTitle: "Save", canSave: canSave, dirty: draft != initial, saving: saving,
            error: error, save: save
        ) {
            Section {
                Picker("Part", selection: $draft.kind) {
                    ForEach(ComponentKind.cases, id: \.1) { kind, _ in
                        Text(GearText.kind(kind)).tag(kind)
                    }
                }
                .onChange(of: draft.kind) { _, kind in
                    // A new part starts from its kind's usual life; an edit keeps what was set.
                    if draft.isNew { draft.replaceKm = Draft.lifeKm(kind) }
                }
                GearTextField(title: "Name", text: $draft.name, prompt: namePrompt)
            }
            .gearRow()

            Section {
                DatePicker("Fitted on", selection: $draft.installed, in: ...Date.now, displayedComponents: .date)
            } footer: {
                Text("Rides from this day on count towards it.")
            }
            .gearRow()

            Section {
                GearNumberField(title: "Replace at", text: $draft.replaceKm, unit: "km", prompt: "none", step: 500)
                GearNumberField(title: "Already ridden", text: $draft.startKm, unit: "km")
            } footer: {
                if draft.component() == nil {
                    Text("Enter distances in km.").foregroundStyle(.dangerInk)
                } else {
                    Text("Blank replace-at: no reminder, just the distance.")
                }
            }
            .gearRow()

            if !draft.isNew {
                if initial.removedAt == nil {
                    Section {
                        // Swaps this sheet for the replace one.
                        Button("Replace with a new one", action: onReplace)
                        Button("Take off the bike", action: takeOff)
                    } footer: {
                        Text("Taken off, it keeps its distance in the bike's history.")
                    }
                    .disabled(saving)
                    .gearRow()
                }
                Section {
                    Button("Delete part", role: .destructive) { confirmDelete = true }
                        .disabled(saving)
                        .confirmationDialog("Delete this part?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { remove() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Its distance goes with it. To keep it in the history, take it off instead.")
                        }
                }
                .gearRow()
            }
        }
    }

    private func save() {
        guard let c = draft.component() else { return }
        run { try await app.api.saveComponent(c) }
    }

    private func takeOff() {
        guard let c = draft.component(removedAt: GearDate.nowMs()) else { return }
        run { try await app.api.saveComponent(c) }
    }

    private func remove() {
        run { try await app.api.deleteComponent(id: initial.id) }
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

/// Fits a new part in place of a worn one. The old one is retired as of
/// the new one's day and keeps its distance in the bike's history.
struct ReplaceComponentEditor: View {
    struct Draft: Equatable {
        var old: ComponentView
        /// The new part's id, made once so a retried save can't fit two.
        var newID: String
        var bikeName: String
        var date: Date
        var name: String
        var replaceKm: String

        init(_ old: ComponentView, on bike: BikeView) {
            self.old = old
            newID = GearLogic.newID("c_")
            bikeName = bike.name
            date = .now
            name = ""
            replaceKm = old.replaceAtM > 0 ? GearNumber.kmField(old.replaceAtM) : ComponentEditor.Draft.lifeKm(old.kind)
        }

        var component: Component? {
            guard let km = GearNumber.parse(replaceKm) else { return nil }
            return Component(
                id: newID, bikeID: old.bikeID, kind: old.kind,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines), installedAt: GearDate.ms(date),
                replaceAtM: km * 1000)
        }
    }

    let initial: Draft
    let onDone: () async -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var saving = false
    @State private var error = ""

    init(_ initial: Draft, onDone: @escaping () async -> Void) {
        self.initial = initial
        self.onDone = onDone
        _draft = State(initialValue: initial)
    }

    /// "tyres": the kind, since a part's own name ("GP5000 28 mm") reads oddly lowercased.
    private var oldLabel: String { GearText.kind(draft.old.kind).lowercased() }
    /// The new part can't go on before the old one did.
    private var earliest: Date { Calendar.current.startOfDay(for: GearDate.date(draft.old.installedAt)) }

    var body: some View {
        GearEditorChrome(
            title: "Replace \(oldLabel)", saveTitle: "Fit", canSave: draft.component != nil && !saving,
            dirty: draft != initial, saving: saving, error: error, save: save
        ) {
            Section {
                DatePicker("Replaced on", selection: $draft.date, in: earliest...max(earliest, .now), displayedComponents: .date)
                GearTextField(title: "New part's name", text: $draft.name, prompt: draft.old.name.isEmpty ? "Optional" : draft.old.name)
                GearNumberField(title: "Replace at", text: $draft.replaceKm, unit: "km", prompt: "none", step: 500)
            } header: {
                Text("New \(oldLabel) on \(draft.bikeName)")
            } footer: {
                if draft.component == nil {
                    Text("Enter a distance in km.").foregroundStyle(.dangerInk)
                } else {
                    Text("The old one keeps its \(GearLogic.kmWhole(draft.old.distanceM)) km in the bike's history.")
                }
            }
            .gearRow()
        }
    }

    private func save() {
        guard let c = draft.component else { return }
        let old = draft.old.id
        saving = true
        error = ""
        Task {
            do {
                try await app.api.saveComponent(c, replaces: old)
                dismiss()
                await onDone()
            } catch {
                self.error = GearText.saveError(error)
            }
            saving = false
        }
    }
}
