import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Logs a workout already done, from text. (S3a)
/// Port of LogWorkout.svelte: Outpost's model reads what was written into a
/// draft; nothing is saved until the athlete has checked it and pressed Save.
struct LogDoneWorkoutScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    private struct Row: Identifiable, Hashable {
        let id: Int
        var name: String
        var sets: [DraftSet]
    }

    @State private var typed = ""
    @State private var reading = false
    @State private var saving = false
    @State private var error = ""
    @State private var read = false
    @State private var name = ""
    @State private var when = Date()
    @State private var minutes = ""
    @State private var exercises: [Row] = []
    @State private var notLogged: [String] = []
    @State private var keySeq = 0
    @FocusState private var focused: Bool

    private var setTotal: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    var body: some View {
        List {
            Section { intro }
                .logRow()
            if read {
                Section {
                    fields
                    if !notLogged.isEmpty {
                        Text("Not logged, since Domestique logs lifting here: \(notLogged.joined(separator: ", ")). Record cardio with your watch or bike computer.")
                            .font(.smallText)
                            .foregroundStyle(.ink)
                            .strengthNotice()
                    }
                } header: {
                    heading("Check it")
                }
                .logRow()
                Section {
                    ForEach($exercises) { $e in
                        exerciseRow($e)
                    }
                    .onDelete { exercises.remove(atOffsets: $0) }
                }
                .logRow()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: PageWidth.narrow)
        .frame(maxWidth: .infinity)
        .background(.bg)
        .navigationTitle("Log a finished workout")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if read {
                Button(saving ? "Saving…" : "Save \(setTotal) \(setTotal == 1 ? "set" : "sets")") { Task { await save() } }
                    .buttonStyle(.primary)
                    .disabled(saving || setTotal == 0)
                    .padding(.horizontal, Space.gutter)
                    .padding(.vertical, Space.s3)
                    .background(.bg)
            }
        }
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = false }
            }
            #endif
        }
        .task { if app.me == nil { await app.refreshMe() } }
    }

    // MARK: - Pieces

    @ViewBuilder private var intro: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if app.me != nil && !app.showsAsk {
                Text("Reading a workout from text needs a model from Outpost, and none is available right now.")
                    .font(.bodyText)
                    .foregroundStyle(.inkMuted)
                // Not a dead end: a recorded workout can still come in as a file.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s3) { elsewhere }
                    VStack(alignment: .leading, spacing: Space.s3) { elsewhere }
                }
            } else {
                Text("Write down what you did. You'll check it before anything is saved.")
                    .font(.bodyText)
                    .foregroundStyle(.inkMuted)
                Text("What did you do?").font(.smallStrong).foregroundStyle(.ink)
                TextField("What did you do?", text: $typed,
                          prompt: Text("This morning: 3x10 push-ups, squats 5x5 at 80, last set only 3. Then a 20 min walk.").foregroundStyle(Color.inkMuted),
                          axis: .vertical)
                    .lineLimit(4...10)
                    .editorField()
                    .focused($focused)
                    .disabled(reading || saving)
                    .accessibilityLabel("What did you do?")
                if read {
                    Button(reading ? "Reading…" : "Read it again") { Task { await readText() } }
                        .buttonStyle(.standard)
                        .disabled(reading || saving || typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.me == nil)
                } else {
                    Button(reading ? "Reading…" : "Read it") { Task { await readText() } }
                        .buttonStyle(.primary)
                        .disabled(reading || saving || typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.me == nil)
                }
            }
            if !error.isEmpty { ErrorText(error) }
        }
        .padding(.top, Space.s2)
    }

    @ViewBuilder private var elsewhere: some View {
        Button("Import a watch or app file in Settings") { nav.open(.settings) }.buttonStyle(.standard)
        Button("Back to workouts") { nav.open(.workouts) }.buttonStyle(.quiet)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.lead)
            .foregroundStyle(.ink)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Name").font(.smallStrong).foregroundStyle(.ink)
                TextField("Name", text: $name).editorField().focused($focused).accessibilityLabel("Name")
            }
            DatePicker("Started", selection: $when, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                .font(.smallStrong)
                .foregroundStyle(.ink)
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Minutes").font(.smallStrong).foregroundStyle(.ink)
                TextField("Minutes", text: $minutes)
                    .editorField()
                    .frame(maxWidth: 120)
                    .focused($focused)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .accessibilityLabel("Minutes")
            }
        }
    }

    private func exerciseRow(_ e: Binding<Row>) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            TextField("Exercise name", text: e.name)
                .editorField()
                .font(.bodyStrong)
                .focused($focused)
                .accessibilityLabel("Exercise name")
            ForEach(Array(e.wrappedValue.sets.enumerated()), id: \.element.id) { j, s in
                HStack(spacing: Space.s2) {
                    Text("\(j + 1)").font(.monoSmall).foregroundStyle(.inkMuted).frame(width: 20).accessibilityHidden(true)
                    TextField("Reps", text: setBinding(e, s.id, \.reps))
                        .editorField()
                        .frame(maxWidth: 72)
                        .focused($focused)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .accessibilityLabel("Set \(j + 1) reps")
                    Text("reps").font(.smallText).foregroundStyle(.inkMuted).accessibilityHidden(true)
                    TextField("BW", text: setBinding(e, s.id, \.weight), prompt: Text("BW").foregroundStyle(Color.inkMuted))
                        .editorField()
                        .frame(maxWidth: 88)
                        .focused($focused)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .accessibilityLabel("Set \(j + 1) weight in kg")
                    Text("kg").font(.smallText).foregroundStyle(.inkMuted).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Button {
                        removeSet(e.wrappedValue.id, s.id)
                    } label: {
                        Image(systemName: "xmark").frame(width: Tap.min, height: Tap.min).contentShape(.rect)
                    }
                    .buttonStyle(.quiet)
                    .accessibilityLabel("Remove set \(j + 1) of \(e.wrappedValue.name)")
                }
            }
        }
        .padding(.vertical, Space.s2)
    }

    private func setBinding(_ e: Binding<Row>, _ id: Int, _ kp: WritableKeyPath<DraftSet, String>) -> Binding<String> {
        Binding(
            get: { e.wrappedValue.sets.first { $0.id == id }?[keyPath: kp] ?? "" },
            set: { v in
                if let j = e.wrappedValue.sets.firstIndex(where: { $0.id == id }) { e.wrappedValue.sets[j][keyPath: kp] = v }
            }
        )
    }

    // MARK: - Actions

    private func nextKey() -> Int {
        keySeq += 1
        return keySeq
    }

    private func removeSet(_ exercise: Int, _ set: Int) {
        guard let i = exercises.firstIndex(where: { $0.id == exercise }) else { return }
        exercises[i].sets.removeAll { $0.id == set }
        if exercises[i].sets.isEmpty { exercises.remove(at: i) }
    }

    private static func failText(_ err: any Error, _ what: String) -> String {
        switch err as? APIError {
        case .offline: "No connection. \(what) needs the Mac Mini."
        case .auth, .notConfigured: "Your Outpost sign-in has expired. Sign in again in Settings."
        case .http(_, let message, _): message
        default: "Something went wrong. Try again."
        }
    }

    private func readText() async {
        guard !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !reading else { return }
        reading = true
        error = ""
        defer { reading = false }
        do {
            let d = try await app.api.parseLog(text: typed)
            name = d.name
            when = Date(timeIntervalSince1970: Double(d.startedAt) / 1000)
            minutes = String(d.minutes)
            exercises = d.exercises.map { e in
                Row(id: nextKey(), name: e.name, sets: e.sets.map {
                    DraftSet(id: nextKey(), reps: String($0.reps), weight: $0.weightKg == 0 ? "" : Format.numberText($0.weightKg))
                })
            }
            notLogged = d.notLogged ?? []
            read = true
            focused = false
            WorkoutActions.say("Read \(exercises.count) \(exercises.count == 1 ? "exercise" : "exercises"). Check it, then save.")
        } catch {
            self.error = Self.failText(error, "Reading a workout")
            WorkoutActions.say(self.error)
        }
    }

    /// The draft as the server takes it, or what's wrong with it.
    private func draft() -> Result<LoggedDraft, Failure> {
        let start = Int64((when.timeIntervalSince1970 * 1000).rounded())
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return .failure(Failure("Give the workout a name.")) }
        if when > Date().addingTimeInterval(5 * 60) { return .failure(Failure("That's in the future.")) }
        guard let mins = Int(minutes.trimmingCharacters(in: .whitespaces)), (1...300).contains(mins) else {
            return .failure(Failure("Minutes must be a whole number from 1 to 300."))
        }
        if exercises.isEmpty { return .failure(Failure("There are no exercises left to log.")) }
        var out: [Exercise] = []
        for e in exercises {
            let en = e.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if en.isEmpty { return .failure(Failure("Every exercise needs a name.")) }
            var sets: [TargetSet] = []
            for s in e.sets {
                guard let reps = Int(s.reps.trimmingCharacters(in: .whitespaces)), reps >= 1 else {
                    return .failure(Failure("\(en): reps must be a whole number of 1 or more."))
                }
                let w = s.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                guard let kg = w.isEmpty ? 0 : Double(w), kg.isFinite, kg >= 0 else {
                    return .failure(Failure("\(en): weight must be 0 or more."))
                }
                sets.append(TargetSet(reps: reps, weightKg: kg))
            }
            out.append(Exercise(name: en, sets: sets, restSeconds: 0))
        }
        return .success(LoggedDraft(name: n, startedAt: start, minutes: mins, exercises: out))
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private func save() async {
        guard !saving else { return }
        let d: LoggedDraft
        switch draft() {
        case .failure(let f):
            error = f.message
            WorkoutActions.say(error)
            return
        case .success(let v):
            d = v
        }
        saving = true
        error = ""
        do {
            let r = try await app.api.saveLogged(d)
            // The summary takes this screen's place, as the PWA's replace.
            var path = nav.path(nav.tab)
            if path.last == .log { path.removeLast() }
            nav.setPath(path + [.summary(id: r.id)], for: nav.tab)
        } catch {
            self.error = Self.failText(error, "Saving")
            saving = false
            WorkoutActions.say(self.error)
        }
    }
}

private extension View {
    func logRow() -> some View {
        listRowBackground(Color.bg)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Space.s2, leading: Space.gutter, bottom: Space.s2, trailing: Space.gutter))
    }
}
