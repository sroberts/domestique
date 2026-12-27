import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One workout saved as two sessions, put back together (Summary.svelte's
/// merge dialog). Pick the other part, read what the merge would make, then
/// merge. Online only: every set of both must be on the server first, or it
/// would merge without them.
struct MergeSheet: View {
    let sessionID: String
    let sameDay: [SessionRef]
    /// The kept session's id, once merged and followed on this device.
    let onMerged: (String) async -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var other: SessionRef?
    @State private var preview: MergePreview?
    @State private var error: String?
    @State private var merging = false
    @State private var merged = 0

    /// - Parameter suggested: straight to the preview with this one.
    init(sessionID: String, sameDay: [SessionRef], suggested: SessionRef? = nil, onMerged: @escaping (String) async -> Void) {
        self.sessionID = sessionID
        self.sameDay = sameDay
        self.onMerged = onMerged
        _other = State(initialValue: suggested)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s3) {
                    if other == nil { picker } else { confirm }
                }
                .padding(Space.gutter)
                .frame(maxWidth: PageWidth.narrow, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(.bg)
            .navigationTitle(other == nil ? "Merge with…" : "Merge into one session?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task(id: other?.id) { await loadPreview() }
        .sensoryFeedback(.success, trigger: merged)
        .interactiveDismissDisabled(merging)
    }

    // MARK: Picking

    private var picker: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("One workout saved as two? Pick the other part.")
                .font(.bodyText)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                Rule()
                ForEach(sameDay) { o in
                    Button {
                        other = o
                    } label: {
                        pickRow(o)
                    }
                    .buttonStyle(.plain)
                    .rowHover()
                    Rule()
                }
            }
        }
    }

    private func pickRow(_ o: SessionRef) -> some View {
        let when = "\(Format.time(o.startedAt))–\(Format.time(o.finishedAt)) · \(o.sets) \(o.sets == 1 ? "set" : "sets")"
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(o.name).font(.bodyStrong).foregroundStyle(.ink)
                Spacer(minLength: Space.s2)
                Text(when).font(.monoSmall).foregroundStyle(.inkMuted)
                Image(systemName: "chevron.right").font(.smallText).foregroundStyle(.inkMuted)
            }
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(o.name).font(.bodyStrong).foregroundStyle(.ink)
                Text(when).font(.monoSmall).foregroundStyle(.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Tap.min, alignment: .leading)
        .padding(.vertical, Space.s2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows what merging would make.")
    }

    // MARK: Confirming

    @ViewBuilder private var confirm: some View {
        if let preview {
            Text("\(preview.name) · \(Format.time(preview.startedAt))–\(preview.finishedAt.map { Format.time($0) } ?? "") · \(preview.sets) sets")
                .font(.monoBody)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                Rule()
                ForEach(Array(preview.plan.enumerated()), id: \.offset) { _, ex in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                        Text(ex.name).font(.bodyText).foregroundStyle(.ink)
                        Spacer(minLength: Space.s2)
                        Text(Self.countText(ex.sets.count, circuit: ex.circuit))
                            .font(.monoSmall)
                            .foregroundStyle(.inkMuted)
                    }
                    .padding(.vertical, Space.s2)
                    .accessibilityElement(children: .combine)
                    Rule()
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("The merged session")
            Text("Kept as the earlier session. Exercises in both carry on where the first part stopped. Heart rate, load and any Whoop recording follow. This can't be undone.")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        } else if error == nil {
            HStack(spacing: Space.s2) {
                ProgressView().controlSize(.small)
                Text("Working out the merged session…")
                    .font(.bodyText)
                    .foregroundStyle(.inkMuted)
            }
            .accessibilityElement(children: .combine)
        }
        if let error {
            Text(error)
                .font(.smallText)
                .foregroundStyle(.dangerInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button(merging ? "Merging…" : "Merge") { Task { await merge() } }
            .buttonStyle(.primary)
            .disabled(preview == nil || merging)
            .padding(.top, Space.s2)
        if sameDay.count > 1 {
            Button("Pick another session") {
                other = nil
                preview = nil
                error = nil
            }
            .buttonStyle(.quiet)
            .disabled(merging)
        }
    }

    /// "4 rounds" for a circuit exercise, "5 sets" otherwise.
    static func countText(_ n: Int, circuit: String?) -> String {
        circuit != nil ? Format.roundsText(n) : "\(n) \(n == 1 ? "set" : "sets")"
    }

    private static func message(_ error: any Error) -> String {
        if case .http(_, let message, _) = error as? APIError, !message.isEmpty { return message }
        return "Couldn't reach the server. Try again when you're connected."
    }

    private func loadPreview() async {
        guard let other else { return }
        preview = nil
        error = nil
        do {
            let p = try await app.api.previewMerge(sessionID, with: other.id)
            if self.other?.id == other.id { preview = p }
        } catch is CancellationError {
        } catch {
            if self.other?.id == other.id { self.error = Self.message(error) }
        }
    }

    private func merge() async {
        guard let other, !merging else { return }
        merging = true
        error = nil
        defer { merging = false }
        await app.engine.flush()
        if (try? await app.store.pendingFor([sessionID, other.id])) != false {
            error = "Some sets are still syncing to the server. Try again in a moment."
            return
        }
        do {
            let res = try await app.api.merge(sessionID, with: other.id)
            await app.engine.followMerges(force: true)
            merged += 1
            dismiss()
            await onMerged(res.id)
        } catch {
            self.error = Self.message(error)
        }
    }
}
