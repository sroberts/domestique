import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Thresholds: FTP and max heart rate, detected unless set here.
/// Saving rescores every activity, so it says so.
struct ThresholdsSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app

    @State private var ftp = ""
    @State private var maxHR = ""
    @State private var saving = false
    @State private var status: SettingsStatus?
    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility sizes the value goes under its name, not beside it.
    private var rowLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s1))
            : AnyLayout(HStackLayout(spacing: Space.s2))
    }

    private enum Field { case ftp, maxHR }

    /// The server's limits (internal/api putAthlete).
    static let ftpRange = 80...600
    static let maxHRRange = 120...230

    var body: some View {
        Section {
            if let a = model.athlete?.data {
                numberRow("FTP", text: $ftp, unit: "W", field: .ftp,
                          prompt: a.ftpDetected.map { "Auto · \($0)" } ?? "Auto",
                          note: (a.ftpDetected.map { "Detected \($0) W from your best 20 minutes." } ?? "Detected once you ride with power.")
                              + " Leave blank to keep detecting.")
                numberRow("Max heart rate", text: $maxHR, unit: "bpm", field: .maxHR,
                          prompt: "Auto · \(a.maxHRWhoop ?? a.maxHRDetected ?? 190)",
                          note: [a.maxHRWhoop.map { "Whoop says \($0)." } ?? a.maxHRDetected.map { "Highest seen: \($0)." },
                                 "Zones and heart-rate load use this."].compactMap { $0 }.joined(separator: " "))
                VStack(alignment: .leading, spacing: Space.s1) {
                    rowLayout {
                        Text("Resting heart rate")
                        if !typeSize.isAccessibilitySize { Spacer(minLength: Space.s3) }
                        Text("\(a.current.restHR) bpm").font(.monoBody)
                    }
                    SettingsNote(a.restHRDetected != nil ? "From Whoop's recent mornings." : "A default until Whoop sends resting heart rate.")
                }
                .accessibilityElement(children: .combine)
                Button {
                    Task { await save(a) }
                } label: {
                    HStack {
                        Text(saving ? "Rescoring…" : "Save")
                        if saving { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(saving || !changed(a))
            } else {
                LoadNote(loaded: model.athlete)
            }
        } header: {
            Text("Thresholds")
        } footer: {
            VStack(alignment: .leading, spacing: Space.s2) {
                if let stale = model.athlete?.stale {
                    SettingsNote(StaleLine.message("thresholds", savedAt: stale))
                }
                StatusLine(status: status)
            }
        }
        .settingsRows()
        .onChange(of: model.athlete?.data, initial: true) { _, a in
            guard let a, !saving else { return }
            ftp = a.ftpOverride.map(String.init) ?? ""
            maxHR = a.maxHROverride.map(String.init) ?? ""
        }
        .onChange(of: ftp) { status = nil }
        .onChange(of: maxHR) { status = nil }
    }

    private func numberRow(_ title: String, text: Binding<String>, unit: String, field: Field, prompt: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            rowLayout {
                Text(title)
                if !typeSize.isAccessibilitySize { Spacer(minLength: Space.s3) }
                HStack(spacing: Space.s2) {
                    TextField(title, text: text, prompt: Text(prompt))
                        .font(.monoBody)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .focused($focus, equals: field)
                        .frame(minWidth: 64, maxWidth: typeSize.isAccessibilitySize ? .infinity : 140, alignment: .trailing)
                        .onChange(of: text.wrappedValue) { _, v in
                            // ASCII only: Int() reads no other digits, and an unreadable
                            // value saves as 0, which clears the override.
                            let digits = String(v.filter { $0.isASCII && $0.isNumber }.prefix(3))
                            if digits != v { text.wrappedValue = digits }
                        }
                        .accessibilityLabel(title)
                        .accessibilityValue(text.wrappedValue.isEmpty ? "\(prompt), \(unit)" : "\(text.wrappedValue) \(unit)")
                        .accessibilityHint(note)
                    Text(unit).font(.smallText).foregroundStyle(.inkMuted).fixedSize().accessibilityHidden(true)
                }
            }
            SettingsNote(note).accessibilityHidden(true)
        }
    }

    /// nil leaves an override alone; 0 clears it back to detected.
    static func override(_ text: String, was: Int?) -> Int? {
        let n = Int(text) ?? 0
        return n == (was ?? 0) ? nil : n
    }

    private func changed(_ a: AthleteSettings) -> Bool {
        Self.override(ftp, was: a.ftpOverride) != nil || Self.override(maxHR, was: a.maxHROverride) != nil
    }

    private func save(_ a: AthleteSettings) async {
        let o = AthleteOverrides(ftpOverride: Self.override(ftp, was: a.ftpOverride),
                                 maxHROverride: Self.override(maxHR, was: a.maxHROverride))
        if let f = o.ftpOverride, f != 0, !Self.ftpRange.contains(f) {
            status = .failed("Not saved: FTP is \(Self.ftpRange.lowerBound) to \(Self.ftpRange.upperBound) W, or blank.")
            focus = .ftp
            return
        }
        if let h = o.maxHROverride, h != 0, !Self.maxHRRange.contains(h) {
            status = .failed("Not saved: max heart rate is \(Self.maxHRRange.lowerBound) to \(Self.maxHRRange.upperBound) bpm, or blank.")
            focus = .maxHR
            return
        }
        focus = nil
        saving = true
        status = nil
        do {
            try await app.api.saveAthlete(o)
            saving = false
            await model.loadAthlete(app)
            status = .saved("Saved. Every activity has been rescored.")
        } catch {
            saving = false
            status = .failed(SettingsText.failure(error))
        }
    }
}
