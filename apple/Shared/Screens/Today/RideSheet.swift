import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// What the ride sheet opens on: a plan to change, or a blank day.
struct RideSheetRequest: Identifiable {
    let id = UUID()
    var plan: RidePlan?
    var date: String
}

/// Plan a ride for a day, or change or remove one (RideSheet.svelte).
/// Online only, like the PWA: a save that fails says so and stays open.
struct RideSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private let editing: RidePlan?
    /// Every ride planned from today on, to warn when saving replaces one.
    private let planned: [RidePlan]
    private let onSaved: (String) -> Void
    private let today = localDate()

    @State private var form: RideForm
    @State private var saving = false
    @State private var msg = ""
    @State private var confirmRemove = false

    init(_ request: RideSheetRequest, planned: [RidePlan], onSaved: @escaping (String) -> Void) {
        editing = request.plan
        self.planned = planned
        self.onSaved = onSaved
        if let p = request.plan {
            _form = State(initialValue: RideForm(
                date: p.date, name: p.name, kind: p.kind, minutes: String(p.durationMin), intensity: p.intensity,
                tss: p.tss != 0 ? String(p.tss) : "", notes: p.notes
            ))
        } else {
            _form = State(initialValue: RideForm(
                date: request.date, name: "", kind: .indoor, minutes: "60", intensity: .endurance, tss: "", notes: ""
            ))
        }
    }

    /// Another ride already on the chosen day, which saving replaces.
    private var clash: RidePlan? {
        planned.first { $0.date == form.date && $0.date != editing?.date }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: day, in: dayRange, displayedComponents: .date)
                    if let clash {
                        Text("Replaces \(clash.name), planned that day.")
                            .font(.smallText).foregroundStyle(.inkMuted)
                    }
                    TextField("Ride", text: $form.name, prompt: Text("Zwift: Jungle Circuit, or Endurance, rolling"))
                        #if os(iOS)
                        .textInputAutocapitalization(.sentences)
                        #endif
                        .autocorrectionDisabled()
                    Picker("Where", selection: $form.kind) {
                        Text("Indoor").tag(RideKind.indoor)
                        Text("Outdoor").tag(RideKind.outdoor)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    numberField("Length", text: $form.minutes, unit: "min", prompt: "60")
                    numberField("Target", text: $form.tss, unit: "TSS", prompt: "none")
                    Picker("How hard", selection: $form.intensity) {
                        ForEach(Rides.intensities, id: \.k) { i in
                            Text("\(i.label): \(i.hint)").tag(i.k)
                        }
                        Text("Not set").tag(RideIntensity.unset)
                    }
                } footer: {
                    Text("Target is optional.")
                }
                Section("Notes") {
                    TextField("Notes", text: $form.notes, prompt: Text("The intervals, the route, what to eat"), axis: .vertical)
                        .lineLimit(3...8)
                        .labelsHidden()
                }
                if !msg.isEmpty {
                    Section {
                        Text(msg).font(.smallText).foregroundStyle(.dangerInk)
                    }
                }
                if editing != nil {
                    Section {
                        Button("Remove from the plan", role: .destructive) { confirmRemove = true }
                            .disabled(saving)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(editing != nil ? "Change the ride" : "Plan a ride")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : editing != nil ? "Save" : "Plan it") { Task { await submit() } }
                        .disabled(saving)
                }
            }
            .confirmationDialog("Remove \(editing?.name ?? "the ride") from the plan?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove from the plan", role: .destructive) { Task { await remove() } }
            }
            .interactiveDismissDisabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private func numberField(_ label: String, text: Binding<String>, unit: String, prompt: String) -> some View {
        LabeledContent(label) {
            HStack(spacing: Space.s1) {
                TextField(label, text: text, prompt: Text(prompt))
                    .font(.monoBody)
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .labelsHidden()
                Text(unit).font(.label).foregroundStyle(.inkMuted)
            }
        }
    }

    // MARK: - Day

    private var day: Binding<Date> {
        Binding(
            get: { Date(timeIntervalSince1970: Double(Rides.dateMs(form.date)) / 1000) },
            set: { form.date = localDate($0) }
        )
    }

    private var dayRange: ClosedRange<Date> {
        let from = Date(timeIntervalSince1970: Double(Rides.dateMs(today)) / 1000)
        let to = Date(timeIntervalSince1970: Double(Rides.dateMs(Rides.addDays(today, 365))) / 1000)
        return Calendar.current.startOfDay(for: from)...to
    }

    // MARK: - Saving

    private func submit() async {
        guard !saving else { return }
        let p: RidePlan
        switch Rides.formToPlan(form, today: today) {
        case .problem(let m):
            msg = m
            return
        case .plan(let plan):
            p = plan
        }
        saving = true
        msg = ""
        defer { saving = false }
        let api = app.api
        do {
            if let editing, editing.date != p.date {
                // Moved, not replanned: the ride keeps its id, so a calendar
                // block booked for it follows it to the new day.
                if clash != nil { try await api.clearRidePlan(date: p.date) }
                try await api.moveRidePlan(from: editing.date, to: p.date)
            }
            try await api.saveRidePlan(p)
            onSaved("\(p.name) is planned for \(p.date == today ? "today" : Format.day(Rides.dateMs(p.date))).")
            dismiss()
        } catch {
            msg = "Couldn't save. Check the connection and try again."
        }
    }

    private func remove() async {
        guard let editing, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await app.api.clearRidePlan(date: editing.date)
            onSaved("\(editing.name) is off the plan.")
            dismiss()
        } catch {
            msg = "Couldn't remove it. Check the connection and try again."
        }
    }
}
