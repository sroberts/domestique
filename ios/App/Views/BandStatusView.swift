import DomestiqueDesign
import SwiftUI
import UIKit

/// The paired band: connection, last sync, what's waiting to upload.
struct BandStatusView: View {
    @Environment(BandModel.self) private var band
    @State private var confirmForget = false
    @State private var syncing = false

    var body: some View {
        let s = band.snapshot
        Form {
            if let message = s.bluetoothMessage {
                Section {
                    Text(message)
                    if s.bluetooth == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open iPhone Settings", destination: url)
                    }
                }
                .listRowBackground(Color.surface)
            }

            if let paired = s.paired {
                Section {
                    LabeledContent("Band", value: paired.gen.model)
                    LabeledContent("Name", value: paired.name)
                    LabeledContent("Connection", value: s.connectionText)
                    LabeledContent("Last sync") {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(s.lastSync.map { BandSnapshot.ago($0, now: context.date) } ?? "Never")
                        }
                    }
                }
                .listRowBackground(Color.surface)
            } else {
                Section {
                    NavigationLink("Pair a band") { PairingView() }
                } footer: {
                    Text("Wear the band and keep it near the phone. Domestique keeps it connected and syncs it through the day.")
                }
                .listRowBackground(Color.surface)
            }

            if s.paired != nil || s.pending > 0 {
                Section {
                    LabeledContent("Waiting to upload") {
                        Text("^[\(s.pending) batch](inflect: true)")
                    }
                    if let line = s.uploadLine {
                        Text(line.text).foregroundStyle(line.failed ? Color.danger : Color.inkMuted)
                    }
                } header: {
                    Text("Upload")
                }
                .listRowBackground(Color.surface)
            }

            if let error = s.error {
                Section {
                    Text(error).foregroundStyle(Color.danger)
                }
                .listRowBackground(Color.surface)
            }

            if s.paired != nil {
                Section {
                    Button {
                        Task {
                            syncing = true
                            await band.sync(.manual)
                            syncing = false
                        }
                    } label: {
                        HStack {
                            Text("Sync now")
                            Spacer()
                            if busy(s) { ProgressView().accessibilityLabel("Syncing") }
                        }
                    }
                    .disabled(busy(s))
                } footer: {
                    if s.connection != .ready && s.connection != .draining {
                        Text("Uploads what's waiting. The band syncs once it's connected.")
                    }
                }
                .listRowBackground(Color.surface)

                Section {
                    Button("Forget band", role: .destructive) { confirmForget = true }
                }
                .listRowBackground(Color.surface)
            }

            Section {
                NavigationLink("Server") { ServerView() }
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg)
        .navigationTitle("Band")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget this band?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget band", role: .destructive) { band.forget() }
        } message: {
            Text("The phone stops syncing it. Batches already saved still upload.")
        }
    }
}

extension BandStatusView {
    private func busy(_ s: BandSnapshot) -> Bool {
        syncing || s.connection == .draining || s.uploading
    }
}

extension BandSnapshot {
    /// The last upload, in plain words.
    var uploadLine: (text: String, failed: Bool)? {
        switch upload {
        case .none: nil
        case let .ok(batches, _) where batches > 0: ("Sent \(batches) \(batches == 1 ? "batch" : "batches") to Domestique.", false)
        case .ok: pending == 0 ? ("Nothing waiting.", false) : nil
        case let .failed(why): (why, true)
        }
    }
}
