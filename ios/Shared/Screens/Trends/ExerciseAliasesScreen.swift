import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Exercise names Outpost's System 1 model counted as names already in use
/// ("BB bench" as Bench press), so their lifts share one line. Port of
/// ExerciseAliases.svelte. Each can be undone, by swipe, menu or button; an
/// undone name isn't asked about again. The server has no way to merge or
/// rename by hand, so neither does this screen.
struct ExerciseAliasesScreen: View {
    @Environment(AppModel.self) private var app
    /// A name came apart: Trends loads its lifts again.
    private let onChange: () -> Void

    @State private var aliases: [ExerciseAlias]?
    @State private var failed = false
    @State private var busy: String?
    @State private var status = ""
    @State private var undone = 0

    init(onChange: @escaping () -> Void = {}) {
        self.onChange = onChange
    }

    var body: some View {
        Group {
            if let aliases, !aliases.isEmpty {
                list(aliases)
            } else if aliases != nil {
                scroll {
                    EmptyState("No names counted together", message: "When Outpost's model reads a new exercise name as one already in use, such as \"BB bench\" as Bench press, it shows here and you can undo it.")
                }
            } else if failed {
                scroll {
                    EmptyState("Couldn't load exercise names", message: "No connection. Try again when you can reach the Mac Mini.") {
                        Button("Try again") { Task { await load() } }.buttonStyle(.standard)
                    }
                }
            } else {
                ProgressView("Loading exercise names")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.bg)
        .navigationTitle("Exercise names")
        .task { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.success, trigger: undone)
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

    private func list(_ aliases: [ExerciseAlias]) -> some View {
        List {
            Section {
                ForEach(aliases, id: \.name) { a in
                    row(a)
                        .listRowBackground(Color.bg)
                        .listRowSeparatorTint(.line)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Undo") { Task { await undo(a) } }
                                .tint(.inkMuted)
                        }
                        .contextMenu {
                            Button("Count \(a.name) as its own lift", systemImage: "arrow.uturn.backward") {
                                Task { await undo(a) }
                            }
                        }
                }
            } header: {
                Text("Counted together").dataLabel()
            }
            // A row rather than a footer: a plain list's footer floats on the
            // system background, off the page's own.
            Section {
                VStack(alignment: .leading, spacing: Space.s2) {
                    Text("Outpost's model counted these names as ones already in use, so their lifts share one line. Undo one and it's its own lift again; it isn't asked about again.")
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
        .frame(maxWidth: PageWidth.list)
        .frame(maxWidth: .infinity)
    }

    private func row(_ a: ExerciseAlias) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s3) {
                names(a)
                Spacer(minLength: Space.s2)
                undoButton(a)
            }
            VStack(alignment: .leading, spacing: Space.s2) {
                names(a)
                undoButton(a)
            }
        }
        .padding(.vertical, Space.s1)
    }

    private func names(_ a: ExerciseAlias) -> some View {
        let from = Text(a.name).font(.bodyStrong).foregroundStyle(.ink)
        let to = Text(a.to).font(.bodyStrong).foregroundStyle(.ink)
        return Text("\(from) counted as \(to)")
            .font(.bodyText)
            .foregroundStyle(.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func undoButton(_ a: ExerciseAlias) -> some View {
        Button(busy == a.name ? "Undoing…" : "Undo") { Task { await undo(a) } }
            .buttonStyle(.quiet)
            .disabled(busy != nil)
            .accessibilityLabel("Stop counting \(a.name) as \(a.to)")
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
            aliases = try await app.api.exerciseAliases()
            failed = false
        } catch {
            if aliases == nil { failed = true }
        }
    }

    private func undo(_ a: ExerciseAlias) async {
        guard busy == nil else { return }
        busy = a.name
        status = ""
        defer { busy = nil }
        do {
            try await app.api.undoAlias(name: a.name)
            aliases?.removeAll { $0.name == a.name }
            undone += 1
            announce("\(a.name) is its own lift again.")
            onChange()
        } catch {
            announce(TrendsFailure.message(error, verb: "undo"))
        }
    }

    private func announce(_ text: String) {
        status = text
        AccessibilityNotification.Announcement(text).post()
    }
}

/// What a write on these screens says when it fails, as the PWA does.
enum TrendsFailure {
    static func message(_ error: any Error, verb: String) -> String {
        switch error as? APIError {
        case .offline: "No connection. Try again when you can reach the Mac Mini."
        case .auth, .notConfigured: "The server didn't accept this device's token. Save a new one in Settings."
        case .http(_, let message, _) where !message.isEmpty: message
        default: "Couldn't \(verb) that. Try again."
        }
    }
}
