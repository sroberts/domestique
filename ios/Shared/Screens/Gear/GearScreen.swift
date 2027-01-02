import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Bikes, components and sensors, with wear (Gear.svelte). Distances come
/// from the rides; this screen sets what's fitted and when it's due. Writes
/// go straight to the server, never the offline queue, so a saved copy is
/// read-only.
struct GearScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    @State private var gear: GearView?
    @State private var stale: Date?
    @State private var failed = false
    @State private var auth = false

    @State private var suggestions: [GearSuggestion] = []
    @State private var suggesting = ""
    @State private var suggestMessage = ""

    @State private var sheet: GearSheet?
    @State private var confirm: GearConfirm?
    /// A write from a swipe or a menu that failed, for the alert.
    @State private var actionError: String?
    @State private var working = false
    @State private var showRetired = false
    @State private var saved = 0
    @State private var width: CGFloat = 0

    /// A saved copy can't be changed: writes need the server.
    private var readOnly: Bool { stale != nil }

    var body: some View {
        content
            .background(.bg)
            .navigationTitle("Gear")
            .toolbar { toolbar }
            .task { await load() }
            .sheet(item: $sheet) { s in editor(s) }
            .confirmationDialog(
                confirm?.title ?? "", isPresented: confirmShown, titleVisibility: .visible, presenting: confirm
            ) { c in
                Button("Delete", role: .destructive) { remove(c) }
                Button("Cancel", role: .cancel) {}
            } message: { c in
                if let m = c.message { Text(m) }
            }
            .alert("Couldn't save", isPresented: errorShown, presenting: actionError) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .sensoryFeedback(.success, trigger: saved)
    }

    // MARK: - States

    @ViewBuilder private var content: some View {
        if let g = gear {
            if g.bikes.isEmpty && g.sensors.isEmpty {
                ScrollView { emptyState(g).padding(.horizontal, Space.gutter) }
                    .refreshable { await load() }
            } else {
                list(g)
            }
        } else if failed {
            ScrollView {
                Group {
                    if auth {
                        EmptyState("Sign in to see gear", message: "The server wants a sign-in, and gear hasn't been opened on this device before.") {
                            Button("Sign in") { nav.open(.settings) }.buttonStyle(.standard)
                        }
                    } else {
                        EmptyState("Gear needs the server", message: "There's no connection, and gear hasn't been opened on this device before.") {
                            Button("Try again") { Task { await load() } }.buttonStyle(.standard)
                        }
                    }
                }
                .padding(.horizontal, Space.gutter)
            }
            .refreshable { await load() }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Loading gear")
        }
    }

    private func emptyState(_ g: GearView) -> some View {
        let fills = g.rides > 0
            ? "Distance fills in from the \(GearText.rides(g.rides)) already imported."
            : "Distance fills in from your rides as they're imported."
        return EmptyState("Add your first bike", message: "\(fills) Then add the chain and tyres, and each shows when it's due.") {
            VStack(alignment: .leading, spacing: Space.s4) {
                Button("Add a bike") { addBike() }
                    .buttonStyle(.primary)
                    .frame(maxWidth: 520)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { sensorPrompt }
                    VStack(alignment: .leading, spacing: 0) { sensorPrompt }
                }
            }
            .padding(.top, Space.s3)
        }
    }

    @ViewBuilder private var sensorPrompt: some View {
        Text("Chest strap? ").font(.smallText).foregroundStyle(.inkMuted)
        Button("Track its battery") { addSensor() }
            .buttonStyle(.quiet)
            .padding(.horizontal, -Space.s2)
        Text(" by hours of use.").font(.smallText).foregroundStyle(.inkMuted)
    }

    // MARK: - The list

    private func list(_ g: GearView) -> some View {
        let active = g.bikes.filter { !$0.retired }
        let retired = g.bikes.filter(\.retired)
        let first = sensorsFirst(g, active: active)
        return List {
            if let stale {
                StaleLine("gear", savedAt: stale, note: "Changes need the server.")
                    .listRowBackground(Color.bg)
                    .listRowSeparator(.hidden)
            }
            if !suggestions.isEmpty && !readOnly {
                GearSuggestionsSection(suggestions: suggestions, busy: suggesting, message: suggestMessage, decide: decide)
            }
            if first { sensorSection(g) }
            ForEach(active) { bikeSection($0) }
            if !g.unmatchedGear.isEmpty { unmatchedSection(g.unmatchedGear) }
            if !first { sensorSection(g) }
            if !retired.isEmpty {
                Section {
                    Button {
                        withAnimation(Motion.state) { showRetired.toggle() }
                    } label: {
                        HStack {
                            Text("Retired bikes (\(retired.count))").font(.smallStrong).foregroundStyle(.inkMuted)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.inkMuted)
                                .rotationEffect(.degrees(showRetired ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showRetired ? "Shown" : "Hidden")
                    .padding(.top, Space.s4)
                }
                .listRowBackground(Color.bg)
                if showRetired { ForEach(retired) { bikeSection($0) } }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, Tap.min)
        // A readable column on a wide window, like the PWA's page-list width.
        .contentMargins(.horizontal, max(0, (width - PageWidth.list) / 2), for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .refreshable { await load() }
    }

    /// Due and soon rise to the top: sensors go first when they're more urgent than the first bike.
    private func sensorsFirst(_ g: GearView, active: [BikeView]) -> Bool {
        let worst = g.sensors.filter { !$0.retired }.map { Self.rank($0.status) }.max() ?? 0
        return worst > 0 && worst > (active.first.map { Self.rank($0.status) } ?? 0)
    }

    private static func rank(_ s: GearStatus) -> Int {
        switch s {
        case .soon: 1
        case .due: 2
        default: 0
        }
    }

    private func bikeSection(_ b: BikeView) -> some View {
        Section {
            RowTap(readOnly ? nil : { editBike(b) }) { BikeHeader(bike: b) }
                .padding(.top, Space.s3)
                .listRowSeparator(.hidden, edges: .top)
                .contextMenu { if !readOnly { bikeMenu(b) } }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !readOnly {
                        Button("Edit") { editBike(b) }.tint(.inkMuted)
                    }
                }
            ForEach(b.components) { c in
                ComponentRow(
                    part: c, edit: readOnly ? nil : { editPart(c, on: b) },
                    replace: c.status != .ok && !b.retired && !readOnly ? { replacePart(c, on: b) } : nil)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !readOnly { partSwipes(c, on: b) }
                    }
                    .contextMenu { if !readOnly { partMenu(c, on: b) } }
            }
            if b.components.isEmpty && !b.retired {
                Text("Add the chain and tyres to see when each is due.")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            }
            if !b.retired {
                Button { addPart(b) } label: {
                    Label("Add part", systemImage: "plus").font(.bodyStrong)
                }
                .buttonStyle(.quiet)
                .disabled(readOnly)
                .accessibilityLabel("Add a part to \(b.name)")
            }
            if !b.history.isEmpty {
                DisclosureGroup {
                    ForEach(b.history) { HistoryRow(part: $0) }
                } label: {
                    Text("Replaced parts (\(b.history.count))").font(.smallStrong).foregroundStyle(.inkMuted)
                }
                .tint(.inkMuted)
            }
        }
        .listRowBackground(Color.bg)
        .listRowSeparatorTint(.line)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    @ViewBuilder private func bikeMenu(_ b: BikeView) -> some View {
        Button("Edit", systemImage: "pencil") { editBike(b) }
        if !b.retired {
            Button("Add part", systemImage: "plus") { addPart(b) }
            Button("Retire", systemImage: "archivebox") { setRetired(b, true) }
        } else {
            Button("Back in use", systemImage: "arrow.uturn.backward") { setRetired(b, false) }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { confirm = .bike(b) }
    }

    @ViewBuilder private func partSwipes(_ c: ComponentView, on b: BikeView) -> some View {
        Button("Delete", role: .destructive) { confirm = .part(c) }
        if !b.retired {
            Button("Replace") { replacePart(c, on: b) }.tint(.signalInk)
        }
    }

    @ViewBuilder private func partMenu(_ c: ComponentView, on b: BikeView) -> some View {
        Button("Edit", systemImage: "pencil") { editPart(c, on: b) }
        if !b.retired {
            Button("Replace with a new one", systemImage: "arrow.triangle.2.circlepath") { replacePart(c, on: b) }
            Button("Take off the bike", systemImage: "minus.circle") { takeOff(c) }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { confirm = .part(c) }
    }

    private func sensorSection(_ g: GearView) -> some View {
        Section {
            Text("Sensors")
                .font(.lead)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Space.s3)
                .listRowSeparator(.hidden, edges: .top)
            ForEach(g.sensors) { s in
                SensorRow(
                    sensor: s, edit: readOnly ? nil : { editSensor(s) },
                    newBattery: s.retired || readOnly ? nil : { newBattery(s) })
                    .disabled(working)
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        if !s.retired && !readOnly {
                            Button("New battery") { newBattery(s) }.tint(.signalInk)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !readOnly {
                            Button("Delete", role: .destructive) { confirm = .sensor(s) }
                        }
                    }
                    .contextMenu {
                        if !readOnly {
                            Button("Edit", systemImage: "pencil") { editSensor(s) }
                            if !s.retired { Button("New battery", systemImage: "battery.100") { newBattery(s) } }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { confirm = .sensor(s) }
                        }
                    }
            }
            if !g.sensors.isEmpty {
                Text("Hours count every activity with heart rate from a chest strap or head unit, not Whoop.")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            }
            Button { addSensor() } label: {
                Label("Add sensor", systemImage: "plus").font(.bodyStrong)
            }
            .buttonStyle(.quiet)
            .disabled(readOnly)
        }
        .listRowBackground(Color.bg)
        .listRowSeparatorTint(.line)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private func unmatchedSection(_ unmatched: [UnmatchedGear]) -> some View {
        Section {
            ForEach(unmatched, id: \.name) { u in
                VStack(alignment: .leading, spacing: Space.s2) {
                    Text("\(GearText.rides(u.rides)) (\(GearLogic.kmWhole(u.distanceM)) km) from Strava on **“\(u.name)”** count towards no bike.")
                        .font(.smallText)
                        .foregroundStyle(.ink)
                    Button("Add it as a bike") { addBike(name: u.name) }
                        .buttonStyle(.standard)
                        .disabled(readOnly)
                    Text("Or add the name to a bike's other names.")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                }
                .padding(.vertical, Space.s3)
            }
        }
        .listRowBackground(Color.bg)
        .listRowSeparatorTint(.line)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let g = gear, !(g.bikes.isEmpty && g.sensors.isEmpty) {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add bike", systemImage: "bicycle") { addBike() }
                        .keyboardShortcut("n", modifiers: .command)
                    Button("Add sensor", systemImage: "waveform.path.ecg") { addSensor() }
                } label: {
                    Label("Add", systemImage: "plus")
                } primaryAction: {
                    addBike()
                }
                .disabled(readOnly)
                .accessibilityHint("Adds a bike. Hold for a sensor.")
                .help("Add a bike or a sensor")
            }
        }
    }

    // MARK: - Sheets

    @ViewBuilder private func editor(_ s: GearSheet) -> some View {
        let done = { await reloadAfterSave() }
        switch s {
        case .bike(let d): BikeEditor(d, onDone: done)
        case .sensor(let d): SensorEditor(d, onDone: done)
        case .replace(let d): ReplaceComponentEditor(d, onDone: done)
        case .part(let d):
            ComponentEditor(d, onDone: done) {
                guard let b = gear?.bikes.first(where: { $0.id == d.bikeID }),
                      let c = b.components.first(where: { $0.id == d.id })
                else { return }
                sheet = .replace(.init(c, on: b))
            }
        }
    }

    private func addBike(name: String = "") {
        let first = !(gear?.bikes.contains { !$0.retired } ?? false)
        sheet = .bike(.new(name: name, first: first))
    }

    private func editBike(_ b: BikeView) { sheet = .bike(.init(b)) }
    private func addPart(_ b: BikeView) { sheet = .part(.new(bike: b)) }
    private func editPart(_ c: ComponentView, on b: BikeView) { sheet = .part(.edit(c, on: b)) }
    private func replacePart(_ c: ComponentView, on b: BikeView) { sheet = .replace(.init(c, on: b)) }
    private func addSensor() { sheet = .sensor(.new()) }
    private func editSensor(_ s: SensorView) { sheet = .sensor(.edit(s)) }

    // MARK: - Writes, online only

    private func newBattery(_ s: SensorView) {
        var sensor = s.sensor
        sensor.batteryAt = GearDate.nowMs()
        perform { try await app.api.saveSensor(sensor) }
    }

    private func takeOff(_ c: ComponentView) {
        var part = c.component
        part.removedAt = GearDate.nowMs()
        perform { try await app.api.saveComponent(part) }
    }

    private func setRetired(_ b: BikeView, _ retired: Bool) {
        var bike = b.bike
        bike.retired = retired
        if retired { (bike.defaultRide, bike.defaultVirtual) = (false, false) }
        perform { try await app.api.saveBike(bike) }
    }

    private func remove(_ c: GearConfirm) {
        perform {
            switch c {
            case .bike(let b): try await app.api.deleteBike(id: b.id)
            case .part(let p): try await app.api.deleteComponent(id: p.id)
            case .sensor(let s): try await app.api.deleteSensor(id: s.id)
            }
        }
    }

    private func perform(_ write: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                try await write()
                await reloadAfterSave()
            } catch {
                actionError = GearText.saveError(error)
            }
        }
    }

    private func decide(_ s: GearSuggestion, _ accept: Bool) {
        guard suggesting.isEmpty else { return }
        suggesting = s.id
        suggestMessage = ""
        Task {
            defer { suggesting = "" }
            do {
                if accept { try await app.api.acceptGearSuggestion(id: s.id) } else { try await app.api.dismissGearSuggestion(id: s.id) }
                withAnimation(Motion.state) { suggestions.removeAll { $0.id == s.id } }
                if accept { await reloadAfterSave() }
            } catch {
                suggestMessage = GearText.saveError(error)
            }
        }
    }

    private func reloadAfterSave() async {
        saved &+= 1
        await load()
    }

    // MARK: - Loading

    private func load() async {
        let r = await app.load(Endpoints.gear())
        gear = r.data
        stale = r.stale
        failed = r.data == nil
        auth = r.auth
        // Parts read from the ride notes, when there's a model. Optional:
        // offline or without one, there's simply nothing to offer.
        let api = app.api
        suggestions = (try? await api.gearSuggestions().suggestions) ?? []
    }

    private var confirmShown: Binding<Bool> {
        Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
    }
}

/// The sheet up: one of the editors with what it opened on.
enum GearSheet: Identifiable {
    case bike(BikeEditor.Draft)
    case part(ComponentEditor.Draft)
    case replace(ReplaceComponentEditor.Draft)
    case sensor(SensorEditor.Draft)

    var id: String {
        switch self {
        case .bike(let d): "bike:\(d.id)"
        case .part(let d): "part:\(d.id)"
        case .replace(let d): "replace:\(d.old.id)"
        case .sensor(let d): "sensor:\(d.id)"
        }
    }
}

/// A delete from a swipe or a menu, waiting on its confirmation.
enum GearConfirm {
    case bike(BikeView)
    case part(ComponentView)
    case sensor(SensorView)

    var title: String {
        switch self {
        case .bike(let b): "Delete \(b.name.isEmpty ? "this bike" : b.name) and its parts?"
        case .part(let c): "Delete the \(c.label.lowercased())?"
        case .sensor(let s): "Delete \(s.name.isEmpty ? "this sensor" : s.name)?"
        }
    }

    var message: String? {
        switch self {
        case .bike: "Retiring keeps the history; deleting removes it."
        case .part: "Its distance goes with it. To keep it in the history, take it off instead."
        case .sensor: nil
        }
    }
}
