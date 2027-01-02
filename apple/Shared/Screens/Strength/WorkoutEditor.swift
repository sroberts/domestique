import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Edits one workout; `Route.newWorkoutID` makes a new one. (S3a)
/// Port of WorkoutEdit.svelte. Opened just to look, its one action is
/// Start; editing turns it into Save. Unsaved changes hold Back with a
/// discard dialog. Exercises reorder by drag (Reorder on iOS), or Move up
/// and down in each row's menu and VoiceOver's actions.
struct WorkoutEditor: View {
    let id: String
    /// A workout to copy: the new one starts as "… copy".
    let from: String?
    /// In a sheet (Duplicate): Cancel closes it, and saving opens the copy.
    let inSheet: Bool

    init(id: String, from: String? = nil, inSheet: Bool = false) {
        self.id = id
        self.from = from
        self.inSheet = inSheet
        _tid = State(initialValue: id == Route.newWorkoutID ? WorkoutPlan.newId() : id)
        _onServer = State(initialValue: id != Route.newWorkoutID)
    }

    private enum LoadState { case loading, ready, offline, auth, missing, error }

    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.dismiss) private var dismiss

    @State private var load: LoadState = .loading
    @State private var tid: String
    @State private var onServer: Bool
    @State private var draft = WorkoutDraft()
    @State private var initial: [String] = []
    @State private var suggestions: [ExerciseSuggestion] = []
    @State private var saved: Template?
    @State private var open: Set<Int> = []
    @State private var showErrors = false
    @State private var saving = false
    @State private var saveError = ""
    @State private var saveNote = ""
    @State private var removed: RemovedExercise?
    @State private var reordering = false

    @State private var planned: Bool?
    @State private var otherPlan: String?
    @State private var replaced = ""
    @State private var planBusy = false
    @State private var planError = ""

    @State private var running: LocalSession?
    @State private var starting = false

    @State private var typed = ""
    @State private var reading = false
    @State private var readError = ""
    @State private var writeOut = false

    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var deletePlanned = ""
    @State private var deleteToday = false
    @State private var deleteBusy = false
    @State private var duplicate: DuplicateRequest?
    @State private var savedCount = 0

    @FocusState private var focus: EditorFocus?

    private var isNew: Bool { id == Route.newWorkoutID }
    private var dirty: Bool { load == .ready && draft.snapshot != initial }
    private var canStart: Bool { onServer && !dirty && removed == nil }
    private var errorList: [(field: DraftField, message: String)] { showErrors ? draft.validate() : [] }
    private var errors: [DraftField: String] {
        Dictionary(errorList.map { ($0.field, $0.message) }, uniquingKeysWith: { a, _ in a })
    }

    private var title: String {
        switch load {
        case .loading: isNew ? "New workout" : "Workout"
        case .ready: saved?.name ?? (from != nil ? "Copy of workout" : "New workout")
        case .offline: "Editing needs the server"
        case .auth: "Sign in to edit"
        case .missing: "This workout is gone"
        case .error: "Couldn't load this workout"
        }
    }

    var body: some View {
        Group {
            switch load {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                editor
            default:
                ScrollView { state.padding(.horizontal, Space.gutter) }
            }
        }
        .background(.bg)
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationBarBackButtonHidden(dirty && !inSheet)
        .toolbar { toolbar }
        .task { await loadDraft() }
        .onChange(of: dirty) { _, d in if d { saveNote = "" } }
        .onChange(of: focus) { old, _ in left(old) }
        .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text(from != nil && !onServer ? "This copy isn't saved yet." : "Your edits aren't saved.")
        }
        .confirmationDialog(deleteTitle, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(deletePlanned.isEmpty && !deleteToday ? "Delete workout" : "Delete and clear plan", role: .destructive) {
                Task { await delete() }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
        .sheet(item: $duplicate) { d in
            NavigationStack {
                WorkoutEditor(id: Route.newWorkoutID, from: d.id, inSheet: true)
            }
        }
        #if os(iOS)
        .interactiveDismissDisabled(inSheet && dirty)
        #endif
        .sensoryFeedback(.success, trigger: savedCount)
    }

    // MARK: - States

    @ViewBuilder private var state: some View {
        switch load {
        case .offline:
            EmptyState(title, message: "You're offline. Saved workouts can still be started from Workouts; changes wait until you're connected.") {
                HStack(spacing: Space.s3) {
                    Button("Try again") { Task { await loadDraft() } }.buttonStyle(.standard)
                    Button("Back to workouts") { dismiss() }.buttonStyle(.quiet)
                }
            }
        case .auth:
            EmptyState(title, message: "Your Outpost sign-in has expired.") {
                Button("Sign in again") { nav.open(.settings) }.buttonStyle(.standard)
            }
        case .missing:
            EmptyState(title, message: "It may have been deleted. Past sessions of it are still in your history.") {
                Button("Back to workouts") { dismiss() }.buttonStyle(.standard)
            }
        default:
            EmptyState(title, message: "Something went wrong on the way.") {
                Button("Try again") { Task { await loadDraft() } }.buttonStyle(.standard)
            }
        }
    }

    // MARK: - The form

    private var editor: some View {
        List {
            Section { head }
                .editorRow()
            Section {
                ForEach(draft.exercises) { e in
                    ExerciseEditorRow(
                        draft: $draft, id: e.id, isOpen: open.contains(e.id), reordering: reordering, errors: errors,
                        suggestions: suggestions, focus: $focus,
                        onOpen: { openExercise(e.id) },
                        onClose: { closeExercise(e.id) },
                        onRemove: { remove(e.id) }
                    )
                    .editorRow()
                }
                .onMove { from, to in
                    guard let f = from.first else { return }
                    WorkoutActions.say(draft.moveExercise(from: f, to: to))
                }
            } header: {
                Text("Exercises")
                    .font(.bodyStrong)
                    .foregroundStyle(.ink)
                    .textCase(nil)
                    .accessibilityAddTraits(.isHeader)
            }
            Section { foot }
                .editorRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        #endif
        .frame(maxWidth: PageWidth.list)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    @ViewBuilder private var head: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            let shape = draft.template(id: tid).exercises
            if !shape.isEmpty, draft.exercises.contains(where: { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }) {
                Text("\(WorkoutPlan.sizeText(shape)) · \(Templates.shapeText(shape))")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }

            // Today's plan is saved the moment it's changed, apart from Save.
            if onServer, let planned {
                VStack(alignment: .leading, spacing: Space.s2) {
                    Text(planned
                         ? (replaced.isEmpty ? "Today's plan." : "Today's plan now, in place of \(replaced).")
                         : otherPlan.map { "Today's plan is \($0)." } ?? "Nothing planned today.")
                        .font(.smallText)
                        .foregroundStyle(.ink)
                    Button(planned ? "Clear today's plan" : otherPlan != nil ? "Plan this instead" : "Make it today's plan") {
                        Task { await togglePlan() }
                    }
                    .buttonStyle(.standard)
                    .disabled(planBusy)
                    if !planError.isEmpty { ErrorText(planError) }
                }
            }

            if app.sync.status == .offline {
                Text("You're offline. Saving needs the server; your edits stay on this screen until then.")
                    .font(.smallText)
                    .foregroundStyle(.ink)
                    .strengthNotice()
            }

            if !errorList.isEmpty { errorSummary }

            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Name").font(.smallStrong).foregroundStyle(.ink)
                TextField("Name", text: $draft.name, prompt: Text("Upper B").foregroundStyle(Color.inkMuted))
                    .editorField(invalid: errors[.name] != nil)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    .accessibilityLabel("Name")
                if let e = errors[.name] { ErrorText(e) }
            }

            if app.showsAsk { writeOutBox }
        }
        .padding(.top, Space.s2)
    }

    private var errorSummary: some View {
        let list = errorList
        return VStack(alignment: .leading, spacing: Space.s2) {
            Text("\(list.count == 1 ? "One thing to fix" : "\(list.count) things to fix") before saving")
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(list.enumerated()), id: \.offset) { _, item in
                Button("\(draft.fieldName(item.field)): \(item.message)") { jump(to: item.field) }
                    .buttonStyle(.plain)
                    .font(.smallText)
                    .foregroundStyle(.dangerInk)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.dangerInk, lineWidth: RuleWidth.hairline))
    }

    /// "Write it out": Outpost's model turns "5x5 squat at 100, 3x8 RDL 80"
    /// into exercises. Nothing is saved until Save.
    private var writeOutBox: some View {
        DisclosureGroup("Write it out instead", isExpanded: $writeOut) {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text("Type the workout the way you'd jot it down")
                    .font(.smallStrong)
                    .foregroundStyle(.ink)
                TextField("Workout as text", text: $typed,
                          prompt: Text("5x5 back squat at 100, 3x8 RDL 80, 3x10 split squat 20s, rest 2 min").foregroundStyle(Color.inkMuted),
                          axis: .vertical)
                    .lineLimit(3...8)
                    .editorField()
                    .focused($focus, equals: .text)
                    .accessibilityLabel("Type the workout the way you'd jot it down")
                Button(reading ? "Reading…" : "Fill in the exercises") { Task { await fillFromText() } }
                    .buttonStyle(.standard)
                    .disabled(reading || typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !readError.isEmpty { ErrorText(readError) }
            }
            .padding(.top, Space.s2)
        }
        .font(.bodyStrong)
        .foregroundStyle(.ink)
        .tint(.ink)
    }

    @ViewBuilder private var foot: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Button { addExercise() } label: { Label("Add exercise", systemImage: "plus") }
                .buttonStyle(.standard)
                .disabled(reordering)
            if let e = errors[.exercises] { ErrorText(e) }
            if onServer, !inSheet {
                HStack(spacing: Space.s3) {
                    Button("Duplicate") { duplicate = DuplicateRequest(id: tid) }.buttonStyle(.standard)
                    Button("Delete workout") { Task { await askDelete() } }.buttonStyle(.danger)
                }
                .padding(.top, Space.s4)
            }
        }
        .padding(.bottom, Space.s4)
    }

    /// Undo for a removal, the save's outcome, and the one action.
    @ViewBuilder private var bar: some View {
        VStack(spacing: Space.s2) {
            if let removed {
                HStack {
                    Text("\(removed.label) removed.").font(.smallText).foregroundStyle(.ink)
                    Spacer()
                    Button("Undo") { undoRemove() }.buttonStyle(.standard)
                }
            }
            if !saveError.isEmpty { ErrorText(saveError).frame(maxWidth: .infinity, alignment: .leading) }
            if !saveNote.isEmpty {
                Text(saveNote).font(.smallText).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading)
            }
            if canStart, let running {
                Button("Resume \(running.session.name)") { nav.open(.session(id: running.id)) }.buttonStyle(.primary)
            } else if canStart {
                Button(starting ? "Starting…" : "Start \(draft.name.trimmingCharacters(in: .whitespaces))") { Task { await start() } }
                    .buttonStyle(.primary)
                    .disabled(starting)
            } else if saved != nil {
                HStack(spacing: Space.s3) {
                    Button("Undo changes") { revert() }
                        .buttonStyle(.standard)
                        .disabled(saving)
                    Button(saving ? "Saving…" : "Save workout") { Task { await save() } }
                        .buttonStyle(.primary)
                        .disabled(saving)
                }
            } else {
                Button(saving ? "Saving…" : "Save workout") { Task { await save() } }
                    .buttonStyle(.primary)
                    .disabled(saving)
            }
        }
        .padding(.horizontal, Space.gutter)
        .padding(.vertical, Space.s3)
        .background(.bg)
        .overlay(alignment: .top) { Rule() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if inSheet {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { if dirty { confirmDiscard = true } else { dismiss() } }
            }
        } else if dirty {
            ToolbarItem(placement: .cancellationAction) {
                Button("Workouts", systemImage: "chevron.backward") { confirmDiscard = true }
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("Back to workouts")
            }
        }
        if load == .ready {
            ToolbarItem(placement: .confirmationAction) {
                if dirty || !onServer {
                    Button("Save") { Task { await save() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(saving)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    #if os(iOS)
                    Button(reordering ? "Done reordering" : "Reorder exercises", systemImage: "arrow.up.arrow.down") {
                        reordering.toggle()
                        if reordering { focus = nil }
                    }
                    .disabled(draft.exercises.count < 2)
                    #endif
                    if onServer, !inSheet {
                        if let planned {
                            Button(planned ? "Clear today's plan" : "Make it today's plan",
                                   systemImage: planned ? "calendar.badge.minus" : "calendar.badge.plus") {
                                Task { await togglePlan() }
                            }
                        }
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate = DuplicateRequest(id: tid) }
                        Divider()
                        Button("Delete workout…", systemImage: "trash", role: .destructive) { Task { await askDelete() } }
                    }
                }
                .help("More for this workout")
            }
        }
        #if os(iOS)
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { focus = nil }
        }
        #endif
    }

    // MARK: - Loading

    private func loadDraft() async {
        load = .loading
        let source = isNew ? from : id
        let api = app.api
        async let sug = try? api.exercises()
        do {
            let t: Template? = if let source { try await api.template(id: source) } else { nil }
            suggestions = await sug ?? []
            if let t {
                draft = WorkoutDraft(t, copy: isNew)
                if !isNew { saved = t }
            } else {
                draft = WorkoutDraft()
                open = Set(draft.exercises.map(\.id))
            }
            // A copy isn't saved yet, so leaving it asks first.
            initial = from != nil ? [] : draft.snapshot
            load = .ready
            if isNew, from == nil { focus = .name }
        } catch let e as APIError {
            switch e {
            case .offline: load = .offline
            case .auth, .notConfigured: load = .auth
            case .http(404, _, _): load = .missing
            default: load = .error
            }
        } catch {
            load = .error
        }
        if load == .ready {
            running = try? await app.store.activeSession()
            if onServer { await refreshPlan() }
        }
    }

    /// Whether this is today's plan, and the other workout that is, by name,
    /// so planning this one never replaces it unannounced.
    private func refreshPlan() async {
        let p = await app.load(Endpoints.plan(date: localDate()))
        planned = p.stale != nil || p.error ? nil : p.data?.templateID == tid
        guard planned == false, let other = p.data?.templateID else {
            otherPlan = nil
            return
        }
        otherPlan = await app.load(Endpoints.templates()).data?.first { $0.id == other }?.name ?? "another workout"
    }

    private func togglePlan() async {
        guard !planBusy, let was = planned else { return }
        planBusy = true
        planError = ""
        defer { planBusy = false }
        do {
            if was {
                try await app.api.clearPlan(date: localDate())
            } else {
                try await app.api.savePlan(date: localDate(), templateID: tid)
            }
            // The write succeeded, so we know the answer.
            planned = !was
            replaced = was ? "" : otherPlan ?? ""
            otherPlan = nil
            WorkoutActions.say(was ? "Today's plan cleared." : "Today's plan.")
            _ = await app.load(Endpoints.plan(date: localDate())) // refresh the offline copy
        } catch {
            planError = WorkoutActions.planFailText(error)
            WorkoutActions.say(planError)
        }
    }

    // MARK: - Editing

    private func openExercise(_ id: Int) {
        open.insert(id)
        focus = .exerciseName(id)
    }

    private func closeExercise(_ id: Int) {
        open.remove(id)
        focus = nil
    }

    private func addExercise() {
        let id = draft.addExercise()
        open.insert(id)
        removed = nil
        focus = .exerciseName(id)
    }

    private func remove(_ id: Int) {
        guard let i = draft.index(of: id), let r = draft.remove(i) else { return }
        open.remove(id)
        removed = r
        WorkoutActions.say("\(r.label) removed.")
    }

    private func undoRemove() {
        guard let r = removed else { return }
        draft.undo(r)
        removed = nil
        open.insert(r.exercise.id)
        WorkoutActions.say("\(r.label) is back.")
    }

    /// Leaving a field: weights tidy up, and a new exercise's name may
    /// bring last time's sets.
    private func left(_ field: EditorFocus?) {
        switch field {
        case .weight(let e, let s):
            guard let i = draft.index(of: e), let j = draft.exercises[i].sets.firstIndex(where: { $0.id == s }) else { return }
            draft.tidyWeight(i, set: j)
        case .exerciseName(let e):
            guard let i = draft.index(of: e) else { return }
            WorkoutActions.say(draft.pickName(i, from: suggestions))
        default:
            break
        }
    }

    private func jump(to field: DraftField) {
        if let e = field.exercise { open.insert(e) }
        focus = EditorFocus(field)
    }

    private func fillFromText() async {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !reading else { return }
        reading = true
        readError = ""
        defer { reading = false }
        do {
            let parsed = try await app.api.parseTemplate(text: typed)
            let ids = draft.fill(from: parsed)
            open.formUnion(ids)
            typed = ""
            writeOut = false
            WorkoutActions.say("\(ids.count) \(ids.count == 1 ? "exercise" : "exercises") added from your text. Check them, then save.")
            if let first = ids.first { focus = .exerciseName(first) }
        } catch let APIError.http(_, message, _) {
            readError = message
        } catch APIError.offline {
            readError = "No connection. Reading a workout needs the server."
        } catch {
            readError = "Couldn't read that. Try again, or add the exercises below."
        }
    }

    // MARK: - Saving, starting, deleting

    private func save() async {
        guard !saving else { return }
        showErrors = true
        saveError = ""
        let bad = draft.validate()
        if let first = bad.first {
            for b in bad { if let e = b.field.exercise { open.insert(e) } }
            reordering = false
            WorkoutActions.say("\(bad.count == 1 ? "One thing to fix" : "\(bad.count) things to fix") before saving.")
            focus = EditorFocus(first.field)
            return
        }
        saving = true
        let t = draft.template(id: tid)
        do {
            try await app.api.saveTemplate(t)
        } catch {
            saveError = WorkoutActions.failText(error)
            saving = false
            WorkoutActions.say(saveError)
            return
        }
        saving = false
        saved = t
        initial = draft.snapshot
        showErrors = false
        open.removeAll()
        reordering = false
        savedCount += 1
        Task { _ = await app.load(Endpoints.templates()) } // refresh the offline copy
        if inSheet {
            WorkoutsFlash.message = "Saved \(t.name)."
            dismiss()
            nav.open(.workout(id: tid))
            return
        }
        if !onServer {
            onServer = true
            await refreshPlan()
        }
        // Stay here: the bar turns back to Start, so "change a weight, then
        // start" is two taps.
        saveNote = "Saved \(t.name)."
        WorkoutActions.say(saveNote)
    }

    /// Back to the workout as last saved.
    private func revert() {
        guard let saved else { return }
        draft = WorkoutDraft(saved)
        initial = draft.snapshot
        showErrors = false
        removed = nil
        open.removeAll()
        WorkoutActions.say("Changes undone. Back to the saved workout.")
    }

    private func start() async {
        guard !starting else { return }
        starting = true
        saveError = ""
        defer { starting = false }
        do {
            let s = try await WorkoutActions.start(draft.template(id: tid), app: app)
            running = s
            nav.open(.session(id: s.id))
        } catch {
            saveError = "Couldn't start this workout. Try again."
            WorkoutActions.say(saveError)
        }
    }

    private var deleteName: String {
        let n = draft.name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "this workout" : n
    }

    private var deleteTitle: String { "Delete \(deleteName)?" }

    private var deleteMessage: String {
        var m = "Past sessions keep their own copy, so your history stays."
        if !deletePlanned.isEmpty {
            m += " \(deletePlanned) Deleting clears those plans too."
        } else if deleteToday {
            m += " It's today's plan, so today's plan is cleared too."
        }
        return m
    }

    private func askDelete() async {
        deletePlanned = ""
        let p = await app.load(Endpoints.plan(date: localDate()))
        deleteToday = p.stale == nil && p.data?.templateID == tid
        confirmDelete = true
    }

    private func delete() async {
        guard !deleteBusy else { return }
        deleteBusy = true
        defer { deleteBusy = false }
        do {
            if let refused = try await WorkoutActions.delete(tid, clearPlans: deleteToday || !deletePlanned.isEmpty, api: app.api) {
                deletePlanned = refused
                confirmDelete = true
                return
            }
        } catch {
            saveError = WorkoutActions.failText(error)
            WorkoutActions.say(saveError)
            return
        }
        Task { _ = await app.load(Endpoints.templates()) }
        WorkoutsFlash.message = "Deleted \(deleteName)."
        initial = draft.snapshot
        // In a split the editor is the detail's root, which dismiss can't close.
        if inSheet || !nav.remove(.workout(id: id)) { dismiss() }
    }
}

private extension View {
    /// A form row on the page's own ground, with the gutter.
    func editorRow() -> some View {
        listRowBackground(Color.bg)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Space.s2, leading: Space.gutter, bottom: Space.s2, trailing: Space.gutter))
    }
}
