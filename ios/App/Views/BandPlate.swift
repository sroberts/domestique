import SwiftUI

/// The band's state as one glyph on a 44 pt plate over the web view. The
/// words live in the accessibility label and the Band sheet. The PWA leaves
/// room for it (`data-shell="ios"`, web/src/styles/base.css).
struct BandPlate: View {
    @Environment(BandModel.self) private var band
    let action: () -> Void

    /// Width the PWA keeps clear: the plate and its trailing margin.
    static let footprint: CGFloat = 56

    var body: some View {
        let s = band.snapshot
        Button(action: action) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let headline = s.headline(now: context.date)
                Image(systemName: s.glyph)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(s.tone)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.line))
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Band: \(headline)")
                    .accessibilityShowsLargeContentViewer {
                        Label(headline, systemImage: s.glyph)
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the band's status")
        .accessibilitySortPriority(1)
    }
}

extension BandSnapshot {
    /// The pill's words.
    func headline(now: Date) -> String {
        switch bluetooth {
        case .unsupported: return "No Bluetooth"
        case .unauthorized: return "Bluetooth not allowed"
        case .off: return "Bluetooth off"
        case .unknown, .on: break
        }
        guard paired != nil else { return "Not paired" }
        if connection == .draining { return "Syncing" }
        if error != nil { return "Sync failed" }
        if case .failed = upload { return "Upload failed" }
        if let lastSync { return "Synced \(Self.ago(lastSync, now: now))" }
        switch connection {
        case .ready, .connected: return "Connected"
        default: return "Waiting for band"
        }
    }

    /// True when something needs fixing.
    var isFault: Bool {
        switch bluetooth {
        case .unsupported, .unauthorized, .off: return true
        case .unknown, .on: break
        }
        if paired == nil { return false }
        if error != nil { return true }
        if case .failed = upload { return true }
        return false
    }

    /// Danger for faults, ink when connected, dust when idle. Chrome never
    /// wears go or stop.
    var tone: Color {
        if isFault { return .danger }
        if paired == nil { return .inkMuted }
        return connection == .ready || connection == .draining ? .ink : .inkMuted
    }

    /// The plate's glyph. The shape says what the colour says.
    var glyph: String {
        if isFault { return "exclamationmark" }
        if paired == nil { return "circle.dashed" }
        switch connection {
        case .draining: return "arrow.triangle.2.circlepath"
        case .ready: return "circle.fill"
        default: return "circle"
        }
    }

    /// "just now", "5 min ago", "3 h ago", "2 d ago".
    static func ago(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(s / 60)) min ago"
        case ..<86400: return "\(Int(s / 3600)) h ago"
        default: return "\(Int(s / 86400)) d ago"
        }
    }

    /// Why the band can't be reached, if Bluetooth is the reason.
    var bluetoothMessage: String? {
        switch bluetooth {
        case .unsupported: "This device has no Bluetooth."
        case .unauthorized: "Domestique isn't allowed to use Bluetooth. Allow it in iPhone Settings."
        case .off: "Bluetooth is off. Turn it on to sync the band."
        case .unknown, .on: nil
        }
    }

    var connectionText: String {
        switch connection {
        case .none: "Not connected"
        case .connecting: "Waiting for the band to come in range"
        case .connected: "Connecting"
        case .ready: "Connected"
        case .draining: "Syncing"
        }
    }
}
