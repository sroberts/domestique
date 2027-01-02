import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The recordings side by side (Activity.svelte's Versions): one row per
/// measure any of them has, a dash where one didn't measure it. Each column's
/// head picks that recording to see its own charts; again goes back to the
/// combined view. Scrolls sideways when there are more than fit.
struct VersionsTable: View {
    /// In time order (`ActivityText.sorted`).
    let versions: [Version]
    let names: [String: String]
    @Binding var view: String?

    var body: some View {
        let rows = ActivityText.rows(for: versions)
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: Space.s4, verticalSpacing: 0) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(versions) { v in
                        let on = view == v.id
                        Button {
                            view = on ? nil : v.id
                        } label: {
                            Text(names[v.id] ?? v.source)
                                .font(.smallStrong)
                                .foregroundStyle(.ink)
                                .underline(on)
                                .padding(.vertical, Space.s2)
                                .frame(minHeight: Tap.min)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint(on ? "Shows the combined recording" : "Shows this recording's own charts")
                    }
                }
                ForEach(rows) { r in
                    Rule().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(r.label).dataLabel()
                        ForEach(versions) { v in
                            let value = r.value(v)
                            Text(value.isEmpty ? "–" : value)
                                .font(.monoSmall)
                                .foregroundStyle(view == v.id ? .ink : .inkMuted)
                                .fontWeight(view == v.id ? .semibold : .regular)
                                .accessibilityLabel("\(names[v.id] ?? v.source), \(r.label): \(value.isEmpty ? "not measured" : value)")
                        }
                    }
                    .padding(.vertical, Space.s2)
                }
            }
            .fixedSize()
        }
        .scrollIndicators(.hidden)
    }
}
