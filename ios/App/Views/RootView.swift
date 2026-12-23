import SwiftUI

/// The Server screen until a server is set, then the PWA full-screen with
/// the band plate over it.
struct RootView: View {
    @Environment(AppSettings.self) private var settings

    @State private var failure: WebFailure?
    @State private var reloadToken = 0
    @State private var showBand = false

    var body: some View {
        if let url = settings.serverURL {
            ZStack(alignment: .topTrailing) {
                Color.bg.ignoresSafeArea()
                WebView(url: url, reloadToken: reloadToken) { failure = $0 }
                    .id(url.host())
                    .ignoresSafeArea()
                    .accessibilityHidden(failure != nil)
                if let failure { failureView(failure) }
                BandPlate { showBand = true }
                    .padding(.trailing, 12)
                    .padding(.top, 4)
            }
            // One route to the server's address: the plate opens the Band
            // sheet, which pushes Server. The failure screen opens the same
            // sheet.
            .sheet(isPresented: $showBand, onDismiss: {
                // Only a failed page reloads. A changed address loads by
                // itself, and a reload would hurt a live set.
                if failure != nil { failure = nil; reloadToken += 1 }
            }) {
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

    private func failureView(_ why: WebFailure) -> some View {
        VStack(spacing: 16) {
            switch why {
            case .unreachable:
                Text("Can't reach Domestique")
                    .font(.heading(.title2))
                    .foregroundStyle(Color.ink)
                Text("Check that the phone is on the tailnet.")
                    .foregroundStyle(Color.inkMuted)
            case let .blocked(host):
                Text("Can't open \(host)")
                    .font(.heading(.title2))
                    .foregroundStyle(Color.ink)
                Text("This build only opens its own hosts. If that's where you sign in, set OUTPOST_HOST = \(host) in ios/Local.xcconfig and build again.")
                    .foregroundStyle(Color.inkMuted)
            }
            HStack(spacing: 12) {
                Button("Retry") { failure = nil; reloadToken += 1 }
                    .buttonStyle(SignalButtonStyle())
                Button("Band and server") { showBand = true }
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.bg)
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
