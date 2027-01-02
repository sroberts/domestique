import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// A number with its unit in a form row: "Replace at  3000 km". Optional
/// steps for the values people nudge rather than type (a chain's life, a
/// battery's hours).
struct GearNumberField: View {
    let title: String
    @Binding var text: String
    let unit: String
    var prompt = "0"
    /// The amount the stepper moves by; nil for no stepper.
    var step: Double?

    private var valid: Bool { GearNumber.parse(text) != nil }

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s2) {
                TextField(title, text: $text, prompt: Text(prompt))
                    .labelsHidden()
                    .font(.monoBody)
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .foregroundStyle(valid ? Color.ink : .dangerInk)
                    .frame(minWidth: 56, maxWidth: 110)
                Text(unit)
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                    .accessibilityHidden(true)
                if let step {
                    Stepper(title, onIncrement: { nudge(step) }, onDecrement: { nudge(-step) })
                        .labelsHidden()
                        .accessibilityLabel(title)
                        .accessibilityValue("\(text.isEmpty ? prompt : text) \(unit)")
                }
            }
        } label: {
            Text(title)
        }
        .accessibilityElement(children: .contain)
    }

    private func nudge(_ by: Double) {
        let v = max(0, (GearNumber.parse(text) ?? 0) + by)
        // Snap to the step, so 2950 + 500 is 3500, not 3450.
        let snapped = by > 0 ? (v / abs(by)).rounded(.down) * abs(by) : (v / abs(by)).rounded(.up) * abs(by)
        text = snapped > 0 ? GearNumber.field(snapped) : ""
    }
}

/// A text field with its name beside it, the way Settings lays out rows.
struct GearTextField: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    @Binding var text: String
    var prompt = ""
    /// Names and device matches, not prose: no capitals added.
    var plain = false

    var body: some View {
        LabeledContent {
            TextField(title, text: $text, prompt: Text(prompt))
                .labelsHidden()
                // Stacked under its name at the accessibility sizes, so it starts at the edge.
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(plain ? .never : .words)
                #endif
        } label: {
            Text(title)
        }
    }
}

/// An editor sheet's frame: a Form under Cancel and Save, the save's error
/// under everything, and a check before throwing away what was typed.
struct GearEditorChrome<Content: View>: View {
    let title: String
    let saveTitle: String
    let canSave: Bool
    let dirty: Bool
    let saving: Bool
    let error: String
    let save: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            Form {
                content
                if !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.smallText)
                            .foregroundStyle(.dangerInk)
                            .accessibilityAddTraits(.isStaticText)
                    }
                    .listRowBackground(Color.surface)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(.bg)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if dirty { confirmDiscard = true } else { dismiss() }
                    }
                    .disabled(saving)
                    .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().accessibilityLabel("Saving")
                    } else {
                        Button(saveTitle, action: save)
                            .disabled(!canSave)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .interactiveDismissDisabled(dirty || saving)
        .tint(.signalInk)
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 420, idealHeight: 540)
        #endif
        .onChange(of: error) { _, e in
            if !e.isEmpty { AccessibilityNotification.Announcement(e).post() }
        }
    }
}

extension View {
    /// Form rows on the raised surface, as Settings has them.
    func gearRow() -> some View {
        listRowBackground(Color.surface)
    }
}
