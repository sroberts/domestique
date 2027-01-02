import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// What End offers: one clear way out, read in two seconds mid-session.
/// Finish leads (or, with nothing logged, leaving), plan changes sit one
/// step in, and the quiet way back is last.
struct FinishDialog: View {
    let model: SessionModel
    /// Closes the session screen once it's thrown away.
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            if let w = model.w {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.s3) {
                        Text(w.complete ? "Finish?" : "End early?")
                            .font(.screenTitle)
                            .foregroundStyle(.ink)
                            .accessibilityAddTraits(.isHeader)
                        if w.cursor.phase == .active {
                            Text("The set in progress won't be logged.")
                                .font(.bodyText)
                                .foregroundStyle(.inkMuted)
                        }
                        if w.sets.isEmpty {
                            Button("Leave without saving") { run { await model.discard() } }
                                .buttonStyle(.primary)
                        } else {
                            Button(w.complete ? "Finish session" : "Finish session now") { run { await model.finish() } }
                                .buttonStyle(.primary)
                        }
                        changes(w)
                        if w.discardable(now: model.now), !w.sets.isEmpty {
                            discard(w)
                        }
                        Button(w.complete ? "Not yet" : "Keep going") { dismiss() }
                            .buttonStyle(.quiet)
                            .frame(maxWidth: .infinity)
                            .padding(.top, Space.s2)
                            .keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal, Space.gutter)
                    .padding(.vertical, Space.s5)
                }
                .background(.layer)
                .navigationDestination(for: PlanChangeList.self) { _ in
                    ChangePlanSheet(model: model) { dismiss() }
                }
                #if os(iOS)
                .toolbar(.hidden, for: .navigationBar)
                #endif
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.layer)
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }

    /// One change sits here; more go one step in, behind "Change the plan".
    @ViewBuilder private func changes(_ w: LiveWorkout) -> some View {
        let changes = w.planChanges
        if changes.count == 1, let only = changes.first {
            PlanChangeButton(model: model, w: w, change: only) { dismiss() }
        } else if changes.count > 1 {
            NavigationLink(value: PlanChangeList()) {
                HStack {
                    Text("Change the plan")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: Tap.workout)
            }
            .buttonStyle(.standard)
        }
    }

    /// Apart from the ways on: the one that throws the session away, asked
    /// twice so a sweaty thumb can't.
    private func discard(_ w: LiveWorkout) -> some View {
        VStack(spacing: Space.s2) {
            Button {
                confirmDiscard = true
            } label: {
                Text("Discard session (\(w.sets.count) \(w.sets.count == 1 ? "set" : "sets"))")
                    .frame(maxWidth: .infinity, minHeight: Tap.workout)
            }
            .buttonStyle(.danger)
            Text("Discarding removes it from history and training load.")
                .font(.label)
                .foregroundStyle(.inkMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, Space.s3)
        .confirmationDialog("Discard this session?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard session", role: .destructive) { run { await model.discard() } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Its sets come off this device and the server. This can't be undone.")
        }
    }

    /// Closes the sheet, then takes the step: the screen moves on under it.
    private func run(_ step: @escaping @MainActor () async -> Void) {
        dismiss()
        Task { await step() }
    }
}

/// The value "Change the plan" pushes.
struct PlanChangeList: Hashable {}
