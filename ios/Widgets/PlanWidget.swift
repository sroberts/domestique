import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import WidgetKit

/// Today's plan: the workout or ride with its sport block, or a rest day,
/// and the call beside it on the medium size. A tap opens Today, where
/// Start is.
struct PlanWidget: Widget {
    static let kind = "plan"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SnapshotProvider()) { entry in
            PlanView(content: entry.content)
        }
        .configurationDisplayName("Today's plan")
        .description("The workout or ride planned for today.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct PlanView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    let content: WidgetContent

    /// The API's sport string, for the block's colour and glyph.
    private var sport: String? {
        switch content.planKind {
        case .strength: "strength"
        case .ride: "ride"
        case .rest, nil: nil
        }
    }

    private var symbol: String { sport.map(SportStyle.symbol) ?? "bed.double.fill" }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label(content.freshness == .today ? content.planTitle : WidgetContent.openPrompt, systemImage: symbol)
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.planAccessibility)
        .widgetURL(content.route.url)
        .containerBackground(for: .widget) { Color.bg }
    }

    // MARK: Home Screen

    @ViewBuilder private var small: some View {
        if content.freshness == .today {
            VStack(alignment: .leading, spacing: Space.s2) {
                block
                Spacer(minLength: 0)
                Text("Today · \(content.planLabel)").dataLabel().lineLimit(1)
                title(lines: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            OpenPrompt(content: content, text: content.planTitle)
        }
    }

    @ViewBuilder private var medium: some View {
        if content.freshness == .today {
            HStack(alignment: .top, spacing: Space.s4) {
                VStack(alignment: .leading, spacing: Space.s2) {
                    block
                    Spacer(minLength: 0)
                    Text("Today · \(content.planLabel)").dataLabel().lineLimit(1)
                    title(lines: 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text("Recovery").dataLabel()
                    Text(content.scoreText)
                        .font(.numeral(40, relativeTo: .largeTitle, bold: true))
                        .foregroundStyle(.ink)
                        .widgetAccentable()
                    Text(content.verdict)
                        .font(.sans(14, relativeTo: .subheadline))
                        .foregroundStyle(.ink)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            OpenPrompt(content: content, text: content.planTitle)
        }
    }

    @ViewBuilder private var block: some View {
        if let sport, mode == .fullColor {
            SportBlock(sport: sport, size: 36)
        } else {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.ink)
                .frame(width: 36, height: 36)
                .background(Color.surfaceRaised, in: .rect(cornerRadius: Radius.s))
                .widgetAccentable()
        }
    }

    private func title(lines: Int) -> some View {
        Text(content.planTitle)
            .font(.sans(18, relativeTo: .title3, weight: .semibold))
            .foregroundStyle(.ink)
            .lineLimit(lines)
            .minimumScaleFactor(0.7)
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: content.freshness == .today ? symbol : "calendar")
                .font(.system(size: 22, weight: .medium))
                .widgetAccentable()
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            if content.freshness == .today {
                Label {
                    Text("Today · \(content.planLabel)").font(.label).textCase(.uppercase)
                } icon: {
                    Image(systemName: symbol)
                }
                .widgetAccentable()
                Text(content.planTitle).font(.sans(16, relativeTo: .headline, weight: .semibold)).lineLimit(1)
                Text(content.verdict).font(.sans(14, relativeTo: .subheadline)).lineLimit(1).foregroundStyle(.secondary)
            } else {
                Text("Domestique").font(.label).textCase(.uppercase).widgetAccentable()
                Text(content.planTitle).font(.sans(14, relativeTo: .subheadline, weight: .semibold)).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Small", as: .systemSmall) {
    PlanWidget()
} timeline: {
    SnapshotEntry.sample
}

#Preview("Medium", as: .systemMedium) {
    PlanWidget()
} timeline: {
    SnapshotEntry.sample
}
