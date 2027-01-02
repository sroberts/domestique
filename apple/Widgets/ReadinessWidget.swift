import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import WidgetKit

/// Today's call: Whoop's recovery painted as Today's slab, the verdict, and
/// on the medium size the plan and the night's HRV and resting HR. On the
/// Lock Screen: the score and verdict, a recovery gauge, or one line.
struct ReadinessWidget: Widget {
    static let kind = "readiness"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SnapshotProvider()) { entry in
            ReadinessView(content: entry.content)
        }
        .configurationDisplayName("Readiness")
        .description("Today's recovery and the call for the day.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct ReadinessView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    let content: WidgetContent

    private var paint: WidgetPaint { WidgetPaint(mode: mode) }
    private var score: Int? { content.recoveryScore }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: inline
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.readinessAccessibility)
        .widgetURL(content.route.url)
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium { paint.slab(score) } else { Color.clear }
        }
    }

    // MARK: Home Screen

    @ViewBuilder private var small: some View {
        if content.freshness == .today {
            VStack(alignment: .leading, spacing: Space.s1) {
                kicker(day: false)
                scoreText(size: 52)
                Spacer(minLength: 0)
                verdict(lines: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            OpenPrompt(content: content, text: content.verdict)
        }
    }

    @ViewBuilder private var medium: some View {
        if content.freshness == .today {
            HStack(alignment: .top, spacing: Space.s4) {
                VStack(alignment: .leading, spacing: Space.s1) {
                    kicker(day: true)
                    scoreText(size: 64)
                    Spacer(minLength: 0)
                    verdict(lines: 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: Space.s2) {
                    stat(content.planLabel, content.planTitle)
                    if let hrv = content.hrvText { stat("HRV", hrv) }
                    if let rhr = content.restingHRText { stat("Resting HR", rhr) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            OpenPrompt(content: content, text: content.verdict)
        }
    }

    /// The day only where there's room for it.
    private func kicker(day: Bool) -> some View {
        Text(day ? "Recovery · \(content.dayLabel)" : "Recovery")
            .dataLabel(paint.muted(on: score))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func scoreText(size: CGFloat) -> some View {
        Text(content.scoreText)
            .font(.numeral(size, relativeTo: .largeTitle, bold: true))
            .foregroundStyle(paint.ink(on: score))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .widgetAccentable()
    }

    private func verdict(lines: Int) -> some View {
        Text(content.verdict)
            .font(.sans(15, relativeTo: .subheadline, weight: .semibold))
            .foregroundStyle(paint.ink(on: score))
            .lineLimit(lines)
            .minimumScaleFactor(0.8)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).dataLabel(paint.muted(on: score)).lineLimit(1)
            Text(value)
                .font(.sans(15, relativeTo: .subheadline, weight: .semibold))
                .foregroundStyle(paint.ink(on: score))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: Lock Screen

    private var inline: some View {
        Text(content.inlineText)
    }

    @ViewBuilder private var circular: some View {
        if content.freshness == .today, let score {
            Gauge(value: Double(score), in: 0...100) {
                Text("Rec")
            } currentValueLabel: {
                Text("\(score)").font(.numeral(20, relativeTo: .title3, bold: true))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "heart.text.square")
                    .font(.system(size: 22, weight: .medium))
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            if content.freshness == .today {
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    Text("Recovery").font(.label).textCase(.uppercase)
                    Text(content.scoreText).font(.numeral(20, relativeTo: .headline, bold: true)).widgetAccentable()
                }
                Text(content.verdict).font(.sans(14, relativeTo: .subheadline, weight: .semibold)).lineLimit(1)
                Text(content.planTitle).font(.sans(14, relativeTo: .subheadline)).lineLimit(1).foregroundStyle(.secondary)
            } else {
                Text("Domestique").font(.label).textCase(.uppercase).widgetAccentable()
                Text(content.verdict).font(.sans(14, relativeTo: .subheadline, weight: .semibold)).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Small", as: .systemSmall) {
    ReadinessWidget()
} timeline: {
    SnapshotEntry.sample
    SnapshotEntry(date: .now, content: WidgetContent(snapshot: nil, now: .now))
}

#Preview("Medium", as: .systemMedium) {
    ReadinessWidget()
} timeline: {
    SnapshotEntry.sample
}

#Preview("Rectangular", as: .accessoryRectangular) {
    ReadinessWidget()
} timeline: {
    SnapshotEntry.sample
}
