import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Each lift's muscle group, suggested from its name and changeable here, so
/// Today can tell a leg day from an upper-body one. Port of
/// ExerciseGroups.svelte. The groups themselves are the server's fixed set
/// (legs, posterior chain, push, pull, core); a lift can be in one, none,
/// or back on the suggestion.
struct ExerciseGroupsScreen: View {
    @Environment(AppModel.self) private var app
    /// A lift's group changed: Trends loads its sets by group again.
    private let onChange: () -> Void

    @State private var data: ExerciseGroups?
    @State private var failed = false
    @State private var busy: String?
    @State private var status = ""
    @State private var query = ""
    @State private var saved = 0

    /// The picker's tags beyond the group keys.
    private static let none = ""
    private static let suggested = "suggested"

    init(onChange: @escaping () -> Void = {}) {
        self.onChange = onChange
    }

    private var shown: [ExerciseGroup] {
        let all = data?.exercises ?? []
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        Group {
            if let data, !data.exercises.isEmpty {
                list(data)
            } else if data != nil {
                scroll {
                    EmptyState("No lifts yet", message: "Each lift you log gets a muscle group suggested from its name, and you can change it here.")
                }
            } else if failed {
                scroll {
                    EmptyState("Couldn't load muscle groups", message: "No connection. Try again when you can reach the Mac Mini.") {
                        Button("Try again") { Task { await load() } }.buttonStyle(.standard)
                    }
                }
            } else {
                ProgressView("Loading muscle groups")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.bg)
        .navigationTitle("Muscle groups")
        .task { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.selection, trigger: saved)
    }

    private func scroll<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                content()
                statusLine
            }
            .padding(.horizontal, Space.gutter)
            .frame(maxWidth: PageWidth.list, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func list(_ data: ExerciseGroups) -> some View {
        List {
            Section {
                ForEach(shown, id: \.name) { e in
                    row(e, groups: data.groups)
                        .listRowBackground(Color.bg)
                        .listRowSeparatorTint(.line)
                        .swipeActions(edge: .trailing) {
                            if e.chosen {
                                Button("Suggested") { Task { await choose(e.name, Self.suggested) } }
                                    .tint(.inkMuted)
                            }
                        }
                }
            }
            // A row rather than a footer: a plain list's footer floats on the
            // system background, off the page's own.
            Section {
                VStack(alignment: .leading, spacing: Space.s2) {
                    Text("Each lift's group is suggested from its name. Today uses it to tell a leg day from an upper-body one.")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                    statusLine
                }
                .listRowBackground(Color.bg)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: "Find a lift")
        .frame(maxWidth: PageWidth.list)
        .frame(maxWidth: .infinity)
    }

    private func row(_ e: ExerciseGroup, groups: [GroupLabel]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s3) {
                title(e)
                Spacer(minLength: Space.s2)
                picker(e, groups: groups)
            }
            VStack(alignment: .leading, spacing: Space.s1) {
                title(e)
                picker(e, groups: groups)
            }
        }
        .padding(.vertical, Space.s1)
    }

    private func title(_ e: ExerciseGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(e.name).font(.bodyStrong).foregroundStyle(.ink)
            Text(e.chosen ? "Your choice" : "Suggested from the name")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func picker(_ e: ExerciseGroup, groups: [GroupLabel]) -> some View {
        Picker("Group for \(e.name)", selection: Binding(
            get: { e.group?.rawValue ?? Self.none },
            set: { v in Task { await choose(e.name, v) } }
        )) {
            ForEach(groups, id: \.key) { Text($0.label).tag($0.key.rawValue) }
            Text("None").tag(Self.none)
            if e.chosen {
                Divider()
                Text("Back to the suggestion").tag(Self.suggested)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(.bodyText)
        .tint(.ink)
        .disabled(busy != nil)
        .frame(minHeight: Tap.min)
    }

    @ViewBuilder private var statusLine: some View {
        if !status.isEmpty {
            Text(status)
                .font(.smallText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func load() async {
        do {
            data = try await app.api.exerciseGroups()
            failed = false
        } catch {
            if data == nil { failed = true }
        }
    }

    private func choose(_ name: String, _ value: String) async {
        guard busy == nil else { return }
        if value != Self.suggested, data?.exercises.first(where: { $0.name == name })?.group?.rawValue ?? Self.none == value { return }
        busy = name
        status = ""
        defer { busy = nil }
        do {
            if value == Self.suggested {
                try await app.api.resetGroup(name: name)
            } else {
                try await app.api.setGroup(name: name, group: value.isEmpty ? nil : MuscleGroup(rawValue: value))
            }
            saved += 1
            await load()
            onChange()
        } catch {
            status = TrendsFailure.message(error, verb: "save")
            AccessibilityNotification.Announcement(status).post()
        }
    }
}
