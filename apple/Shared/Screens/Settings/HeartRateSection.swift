import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Heart rate for lifting: how per-second heart rate reaches a
/// strength session when there's no band on this phone.
struct HeartRateSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app
    @State private var expanded = false

    private var hrURL: String { "\(model.publicBase(app))/v1/hr" }

    var body: some View {
        Section {
            Text("Whoop's API gives workout summaries but not second-by-second heart rate, which per-set analysis needs. If Whoop's Apple Health integration is on (Whoop app → Settings → Integrations → Apple Health, with heart rate allowed), an iOS Shortcut can forward the samples after each session.")
                .font(.smallText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Set up the Apple Health shortcut", isExpanded: $expanded) {
                step(1, "Shortcuts → new shortcut → **Find Health Samples**: Heart Rate, start date in the last 3 hours.")
                step(2, "**Get Contents of URL**, method POST, with an `Authorization: Bearer opat_…` header from `outpost token create`, to:")
                CopyableValue(label: "URL", value: hrURL)
                CopyableValue(label: "JSON body", value: #"{"source":"health","samples":[{"t":<Start Date>,"bpm":<Value>}…]}"#)
                step(3, "Add it as a Personal Automation when a Whoop workout ends, or run it from the session summary.")
            }
        } header: {
            Text("Heart rate for lifting")
        } footer: {
            SettingsNote("A chest strap recorded by the Wahoo app or head unit works too: import its file and the sets pick up its heart rate.")
        }
        .settingsRows()
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            Text("\(n).").font(.monoBody).foregroundStyle(.inkMuted).accessibilityHidden(true)
            Text(text).font(.smallText).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}
