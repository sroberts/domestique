import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The Activities list on iPad and the Mac: one row per workout in a table
/// that sorts by any column (newest first to start), over what has loaded.
/// A tap or double-click opens a row; its context menu has the row actions.
/// In the Mac's split the table is the list column, and picking a row
/// shows it in the detail (`selectionOpens`).
struct ActivitiesTable<Header: View, Empty: View>: View {
    let rows: [ActivityRow]
    let model: ActivitiesModel
    let actions: RowActions
    /// Selecting one row opens it, and the open row stays selected.
    var selectionOpens = false
    @ViewBuilder let header: () -> Header
    @ViewBuilder let empty: () -> Empty
    let open: (Route) -> Void

    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @AppStorage("activities.filter") private var filterRaw = ActivityFilter.all.rawValue
    @State private var selection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\ActivityRow.activity.startAt, order: .reverse)]

    private var sorted: [ActivityRow] { rows.sorted(using: sortOrder) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header()
                .padding(.horizontal, Space.gutter)
                .padding(.vertical, Space.s3)
            if rows.isEmpty {
                ScrollView {
                    empty().padding(.horizontal, Space.gutter)
                }
            } else {
                table
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.next > 0, !model.rows.isEmpty { older }
        }
    }

    private var table: some View {
        Table(sorted, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Date", value: \.activity.startAt) { r in
                Text("\(Format.relDay(r.startAt)) \(Format.time(r.startAt))")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }
            .width(min: 110, ideal: 130)
            TableColumn("Name", value: \.activity.name) { r in
                HStack(spacing: Space.s2) {
                    SportBlock(sport: r.sport.rawValue, size: 22)
                    Text(r.name).font(.bodyText).lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(r.name), \(SportStyle.label(r.sport.rawValue))")
            }
            .width(min: 180, ideal: 280)
            TableColumn("Time", value: \.tableDuration) { r in
                Text(Format.duration(r.tableDuration)).font(.monoBody)
            }
            .width(min: 60, ideal: 70)
            TableColumn("Distance", value: \.activity.distanceM) { r in
                Text(r.distanceM > 0 && r.sport != .strength ? "\(Format.km(r.distanceM)) km" : "–").font(.monoBody)
            }
            .width(min: 60, ideal: 80)
            TableColumn("TSS", value: \.activity.tss) { r in
                Text(r.tss > 0 ? "\(Int(Format.jsRound(r.tss)))" : "–").font(.monoBody)
            }
            .width(min: 40, ideal: 50)
            TableColumn("NP", value: \.summary.np) { r in
                Text(r.summary.np > 0 ? "\(r.summary.np) W" : "–").font(.monoBody)
            }
            .width(min: 50, ideal: 60)
            TableColumn("Avg HR", value: \.summary.avgHR) { r in
                Text(r.summary.avgHR > 0 ? "\(r.summary.avgHR)" : "–").font(.monoBody)
            }
            .width(min: 50, ideal: 60)
            TableColumn("Strain", value: \.tableStrain) { r in
                Text(r.strain.map { Format.fixed($0, 1) } ?? "–").font(.monoBody)
            }
            .width(min: 50, ideal: 60)
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let id = ids.first, let r = rows.first(where: { $0.id == id }) {
                actions.menu(r, api: app.api, open: open)
            }
        } primaryAction: { ids in
            guard ids.count == 1, let id = ids.first, let r = rows.first(where: { $0.id == id }) else { return }
            open(RowActions.route(r))
        }
        .onChange(of: selection) { _, ids in
            guard selectionOpens, ids.count == 1, let id = ids.first, let r = rows.first(where: { $0.id == id }) else { return }
            let route = RowActions.route(r)
            if nav.path(nav.tab).first != route { open(route) }
        }
        .onChange(of: nav.path(nav.tab).first, initial: true) { _, route in
            guard selectionOpens else { return }
            // The detail opened from elsewhere (a deep link, Spotlight): mark its row.
            let id = route.flatMap { route in rows.first { RowActions.route($0) == route }?.id }
            let want: Set<String> = id.map { [$0] } ?? []
            if selection != want { selection = want }
        }
        .onKeyPress(.return) {
            guard selection.count == 1, let id = selection.first, let r = rows.first(where: { $0.id == id }) else { return .ignored }
            open(RowActions.route(r))
            return .handled
        }
    }

    /// A bar under the table for the next page.
    private var older: some View {
        HStack(spacing: Space.s3) {
            Text("\(model.rows.count) loaded").font(.monoSmall).foregroundStyle(.inkMuted)
            Spacer()
            if model.loading {
                ProgressView().controlSize(.small).accessibilityLabel("Loading older activities")
            } else {
                Button("Show older") {
                    Task { await model.more(app, filter: ActivityFilter(rawValue: filterRaw) ?? .all) }
                }
                .buttonStyle(.standard)
            }
        }
        .padding(.horizontal, Space.gutter)
        .padding(.vertical, Space.s2)
        .background(.bg)
        .overlay(alignment: .top) { Rule() }
    }
}

private extension ActivityRow {
    /// Moving time, or elapsed when nothing measured moving.
    var tableDuration: Int { activity.movingS > 0 ? activity.movingS : activity.elapsedS }
    /// Strain sorts with none below any.
    var tableStrain: Double { activity.strain ?? -1 }
}
