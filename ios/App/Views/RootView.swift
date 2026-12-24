import SwiftUI

/// The Server screen until a server is set, then a stand-in for the native
/// screens, with the band plate where it will sit.
struct RootView: View {
    @Environment(AppSettings.self) private var settings

    @State private var showBand = false

    var body: some View {
        if settings.serverURL != nil {
            ZStack(alignment: .topTrailing) {
                Color.bg.ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("Domestique")
                        .font(.heading(.title2))
                        .foregroundStyle(Color.ink)
                    Text("Native screens are on the way.")
                        .foregroundStyle(Color.inkMuted)
                    Button("Band and server") { showBand = true }
                        .buttonStyle(QuietButtonStyle())
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                BandPlate { showBand = true }
                    .padding(.trailing, 12)
                    .padding(.top, 4)
            }
            // One route to the server's address: the plate opens the Band
            // sheet, which pushes Server.
            .sheet(isPresented: $showBand) {
                NavigationStack {
                    BandStatusView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showBand = false }
                            }
                        }
                }
            }
        } else {
            NavigationStack { SettingsView() }
        }
    }
}

/// DESIGN.md's primary button: graphite on a signal fill, 6 pt corners.
struct SignalButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.graphite)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(
                Color.signalFill.opacity(configuration.isPressed ? 0.85 : 1),
                in: RoundedRectangle(cornerRadius: 6)
            )
    }
}

/// A bordered button in ink, 6 pt corners.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Color.surface.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.line))
    }
}
