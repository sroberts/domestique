import BandKit
import DomestiqueDesign
import SwiftUI

/// Bands nearby. Tap one to pair it.
struct PairingView: View {
    @Environment(BandModel.self) private var band
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var timedOut = false

    var body: some View {
        let s = band.snapshot
        List {
            if let message = s.bluetoothMessage {
                Text(message)
                    .listRowBackground(Color.surface)
            } else if s.found.isEmpty {
                if timedOut {
                    Text("No band found. Check it's charged and not connected to the Whoop app.")
                        .foregroundStyle(Color.inkMuted)
                        .listRowBackground(Color.surface)
                } else {
                    HStack(spacing: 12) {
                        ProgressView().accessibilityLabel("Looking")
                        Text("Looking for bands. Wear yours and keep it near the phone.")
                            .foregroundStyle(Color.inkMuted)
                    }
                    .listRowBackground(Color.surface)
                }
            } else {
                Section {
                    ForEach(s.found) { found in
                        Button {
                            band.pair(found.id)
                            dismiss()
                        } label: {
                            row(found)
                        }
                        .listRowBackground(Color.surface)
                    }
                } footer: {
                    Text("A band on another phone's Whoop app may not show up here.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg)
        .navigationTitle("Pair a band")
        .navigationBarTitleDisplayMode(.inline)
        // Scans while the screen is up and the app is active; leaving either
        // cancels the task, which stops the scan.
        .task(id: phase == .active) {
            guard phase == .active else { return }
            timedOut = false
            await band.scanUntilCancelled()
        }
        .task(id: phase == .active) {
            guard phase == .active else { return }
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { timedOut = true }
        }
    }

    private func row(_ found: BandSnapshot.Found) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(found.name).foregroundStyle(Color.ink)
                Text(found.gen.model).font(.footnote).foregroundStyle(Color.inkMuted)
            }
            Spacer()
            Image(systemName: "cellularbars", variableValue: Self.signal(found.rssi))
                .foregroundStyle(Color.inkMuted)
                .accessibilityLabel(Self.signalLabel(found.rssi))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Pairs this band")
    }

    /// RSSI as a share of four bars.
    static func signal(_ rssi: Int) -> Double {
        switch rssi {
        case (-60)...: 1
        case (-70)...: 0.75
        case (-80)...: 0.5
        default: 0.25
        }
    }

    static func signalLabel(_ rssi: Int) -> String {
        switch rssi {
        case (-60)...: "Strong signal"
        case (-70)...: "Good signal"
        case (-80)...: "Fair signal"
        default: "Weak signal"
        }
    }
}
