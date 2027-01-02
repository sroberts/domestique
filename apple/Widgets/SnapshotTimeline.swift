import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import WidgetKit

/// One moment of a widget: what the last snapshot says, read as of `date`.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent

    /// The gallery's sample, and the shape shown while a widget loads.
    static let sample = SnapshotEntry(
        date: .now,
        content: WidgetContent(
            snapshot: WidgetSnapshot(
                date: localDate(), readinessLevel: .push, readinessTitle: "Go hard today", recoveryScore: 72, hrvMs: 62,
                restingHR: 48, planTitle: "Lower A", planKind: .strength, updatedAt: .now),
            now: .now))
}

/// Reads widget.json from the App Group and never calls the API. The app
/// writes it when Today loads and reloads the timelines; the timeline also
/// turns over at midnight, when today's snapshot becomes yesterday's. With
/// no App Group (an unsigned build) the file isn't there and the widgets
/// say to open Domestique.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (SnapshotEntry) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.read()
        // The gallery shows the sample until the app has written something.
        completion(context.isPreview && snapshot == nil ? .sample : SnapshotEntry(date: now, content: WidgetContent(snapshot: snapshot, now: now)))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.read()
        let midnight = WidgetContent.nextDay(after: now)
        let entries = [
            SnapshotEntry(date: now, content: WidgetContent(snapshot: snapshot, now: now)),
            SnapshotEntry(date: midnight, content: WidgetContent(snapshot: snapshot, now: midnight)),
        ]
        completion(Timeline(entries: entries, policy: .never))
    }
}

/// The widgets' shared look: the painted recovery slab in full colour,
/// plain ink when the Home Screen is tinted or the widget sits on the Lock
/// Screen, where the system paints.
struct WidgetPaint {
    let mode: WidgetRenderingMode

    var fullColor: Bool { mode == .fullColor }

    func slab(_ score: Int?) -> Color {
        guard fullColor, let score else { return .surfaceRaised }
        return RecoveryBand(score: score).fill
    }

    func ink(on score: Int?) -> Color {
        fullColor && score != nil ? .onColor : .ink
    }

    func muted(on score: Int?) -> Color {
        fullColor && score != nil ? Color.onColor.opacity(0.75) : .inkMuted
    }
}

/// "Open Domestique" and, for an earlier day, the day it last saw.
struct OpenPrompt: View {
    let content: WidgetContent
    /// The call's or the plan's prompt.
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(content.freshness == .earlier ? "Today" : "Domestique").dataLabel()
            Text(text)
                .font(.sans(15, relativeTo: .subheadline, weight: .semibold))
                .foregroundStyle(.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            if content.freshness == .earlier {
                Text("Last: \(content.dayLabel)").font(.monoSmall).foregroundStyle(.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
