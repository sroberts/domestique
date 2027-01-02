import DomestiqueCore
import DomestiqueDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Secondary copy in a Settings row or footer.
struct SettingsNote: View {
    private let text: Text

    init(_ text: String) { self.text = Text(text) }
    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.smallText)
            .foregroundStyle(.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What a section shows in place of its data: nothing loaded yet, or why
/// it couldn't load.
struct LoadNote<T>: View {
    let loaded: Loaded<T>?

    var body: some View {
        if let loaded {
            SettingsNote(loaded.auth ? SettingsText.authLoad : "Needs a connection to the server.")
        } else {
            HStack(spacing: Space.s2) {
                ProgressView().controlSize(.small)
                SettingsNote("Loading…")
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A status line under a form: saved, or why not. Read out when it changes.
struct StatusLine: View {
    let status: SettingsStatus?

    var body: some View {
        if let status {
            Text(status.text)
                .font(.smallText)
                .foregroundStyle(status.ok ? Color.ink : .dangerInk)
                .fixedSize(horizontal: false, vertical: true)
                .onAppear { announce(status.text) }
                .onChange(of: status) { _, s in announce(s.text) }
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

struct SettingsStatus: Equatable {
    var ok: Bool
    var text: String

    static func saved(_ text: String = "Saved.") -> SettingsStatus { .init(ok: true, text: text) }
    static func failed(_ text: String) -> SettingsStatus { .init(ok: false, text: text) }
}

/// The words for what went wrong, the way the PWA's Settings says them.
enum SettingsText {
    static let authLoad = "The server wants a sign-in. Check the token under Server."

    /// Why a save didn't go through. `verb` is what was being done.
    static func failure(_ error: any Error, verb: String = "save") -> String {
        switch error as? APIError {
        case .auth, .notConfigured: "The server wants a sign-in. Check the token under Server, then \(verb) again."
        case .offline: "Couldn't reach the server. Nothing was saved."
        case .http(_, let message, _): "Couldn't \(verb): \(sentence(message))"
        case .some(let e): "Couldn't \(verb): \(sentence(e.localizedDescription))"
        case nil: "Couldn't \(verb): \(sentence(error.localizedDescription))"
        }
    }

    /// "out of range" → "Out of range."
    static func sentence(_ s: String) -> String {
        guard let first = s.first else { return s }
        let body = first.uppercased() + s.dropFirst()
        return body.hasSuffix(".") ? body : body + "."
    }

    static func cap(_ s: String) -> String {
        s.prefix(1).uppercased() + s.dropFirst()
    }
}

/// Copies `text`, says so for two seconds, and taps.
struct CopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    init(_ title: String = "Copy", text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        Button(copied ? "Copied" : title) {
            Pasteboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
        .font(.smallStrong)
        .buttonStyle(.borderless)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        .accessibilityLabel(copied ? "Copied" : title)
    }
}

/// A URL or token to copy: the text itself, selectable, with its copy button.
struct CopyableValue: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack {
                Text(label).font(.smallStrong).foregroundStyle(.ink)
                Spacer()
                CopyButton(label == "Token" ? "Copy token" : "Copy", text: value)
            }
            Text(verbatim: value)
                .font(.monoSmall)
                .foregroundStyle(.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(.line, lineWidth: RuleWidth.hairline))
        }
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// "06:40" ↔ a time of day, for the hour-and-minute pickers.
enum ClockText {
    private static var calendar: Calendar { .current }

    /// A time on a fixed day, so ranges compare by clock alone.
    static func date(_ hhmm: String) -> Date? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return at(parts[0], parts[1])
    }

    static func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute)) ?? .distantPast
    }

    static func text(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// The time the way this device shows times ("6:40 AM" or "06:40").
    static func local(_ hhmm: String) -> String {
        date(hhmm).map { $0.formatted(date: .omitted, time: .shortened) } ?? hhmm
    }
}

extension View {
    /// Settings rows sit on the surface colour, like the rest of the app.
    func settingsRows() -> some View {
        listRowBackground(Color.surface)
    }
}
