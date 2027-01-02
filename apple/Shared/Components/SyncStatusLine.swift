import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The offline queue in one quiet line (the PWA's SyncStatus): offline, sets
/// waiting, sign in again. Says nothing when everything is synced.
struct SyncStatusLine: View {
    @Environment(AppModel.self) private var app
    /// Where "Sign in to sync" goes: the server and token.
    let signIn: () -> Void

    var body: some View {
        let s = app.sync
        if s.status != .idle || s.pending > 0 || s.rejected > 0 {
            HStack(spacing: Space.s2) {
                if s.status == .auth {
                    Button(Self.text(s), action: signIn)
                        .buttonStyle(.quiet)
                } else {
                    Circle()
                        .strokeBorder(Color.inkMuted, lineWidth: 1.5)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(Self.text(s))
                        .font(.monoSmall)
                        .foregroundStyle(.inkMuted)
                }
                if s.rejected > 0 {
                    Text("· \(s.rejected) refused by server")
                        .font(.monoSmall)
                        .foregroundStyle(.dangerInk)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.gutter)
            .frame(minHeight: Tap.min)
            .background(.bg)
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }

    /// sync.status in words, with what's waiting.
    static func text(_ s: SyncStatusModel) -> String {
        text(status: s.status, pending: s.pending, sets: s.pendingSets, others: s.pendingOthers)
    }

    static func text(status: SyncStatus, pending: Int, sets: Int, others: Int) -> String {
        let noun = Pending.waitingNoun(sets, others)
        let some = pending > 0
        switch status {
        case .auth: return some ? "Sign in to sync \(noun)" : "Sign in to sync"
        case .offline: return some ? "Offline · \(noun) waiting" : "Offline"
        case .error: return some ? "Retrying · \(noun) waiting" : "Retrying"
        case .syncing: return some ? "Syncing \(noun)" : "Syncing"
        case .idle: return some ? "\(noun) waiting" : "Synced"
        }
    }
}
