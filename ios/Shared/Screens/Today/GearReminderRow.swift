import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One compact line on Today when a part or a battery is due: "Chain on
/// Tarmac: 3,120 of 3,000 km", with Replace as the way to Gear.
struct GearReminderRow: View {
    @Environment(AppModel.self) private var app
    let reload: Int
    let openGear: () -> Void

    @State private var due: [GearReminder] = []

    var body: some View {
        Group {
            if let first = due.first {
                Button(action: openGear) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                        Text(Self.text(first))
                            .font(.smallText)
                            .foregroundStyle(.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: Space.s1) {
                            Text("Replace").font(.smallStrong).foregroundStyle(.ink).underline()
                            if due.count > 1 {
                                Text("· \(due.count - 1) more").font(.smallText).foregroundStyle(.inkMuted)
                            }
                        }
                    }
                    .padding(.vertical, Space.s3)
                    .frame(minHeight: Tap.min)
                    .overlay(alignment: .top) { Rule() }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .rowHover()
                .accessibilityLabel("\(Self.text(first)). Replace\(due.count > 1 ? ", \(due.count - 1) more due" : "")")
                .accessibilityHint("Opens Gear.")
            }
        }
        .task(id: reload) {
            let loaded = await app.load(Endpoints.gear())
            due = loaded.data?.reminders.filter { $0.status == .due } ?? []
        }
    }

    /// The reminder without its trailing "Replace": the action becomes the link.
    static func text(_ r: GearReminder) -> String {
        r.text.replacing(#/\s*Replace( soon)?$/#, with: "")
    }
}
