import SwiftUI

/// A 1 pt tape line: the structural work cards would do elsewhere.
public struct Rule: View {
    private let strong: Bool
    private let axis: Axis

    /// - Parameter strong: the strong line, for the top of a grid or a control's edge.
    public init(strong: Bool = false, axis: Axis = .horizontal) {
        self.strong = strong
        self.axis = axis
    }

    public var body: some View {
        Rectangle()
            .fill(strong ? Color.lineStrong : .line)
            .frame(width: axis == .vertical ? RuleWidth.hairline : nil, height: axis == .horizontal ? RuleWidth.hairline : nil)
            .accessibilityHidden(true)
    }
}

/// The notice over a screen showing saved data with no connection:
/// "No connection. Showing today as of 7:42." `subject` names what's shown,
/// the way the PWA's screens do ("today", "activities", "this activity").
public struct StaleLine: View {
    private let text: String

    /// - Parameters:
    ///   - savedAt: when the data shown was fetched.
    ///   - note: a sentence after, such as "Changes need the Mac Mini."
    public init(_ subject: String, savedAt: Date, now: Date = .now, note: String? = nil) {
        self.text = Self.message(subject, savedAt: savedAt, now: now, note: note)
    }

    /// The notice's words. A time today; a weekday and time this week; a date before that.
    public static func message(_ subject: String, savedAt: Date, now: Date = .now, note: String? = nil, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
        if !calendar.isDate(savedAt, inSameDayAs: now) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: savedAt), to: calendar.startOfDay(for: now)).day ?? 0
            style = days < 7 ? style.weekday(.abbreviated) : style.day().month(.abbreviated)
        }
        let line = "No connection. Showing \(subject) as of \(savedAt.formatted(style))."
        return note.map { "\(line) \($0)" } ?? line
    }

    public var body: some View {
        Text(text)
            .font(.smallText)
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
            .accessibilityElement(children: .combine)
    }
}

/// A screen with nothing to show yet: what's missing, how it fills, and one
/// way forward. Left-aligned, like the rest of the page.
public struct EmptyState<Actions: View>: View {
    private let title: String
    private let message: String
    private let actions: Actions

    public init(_ title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text(title)
                .font(.screenTitle)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.bodyText)
                .foregroundStyle(.inkMuted)
                .frame(maxWidth: 520, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s7)
    }
}

public extension EmptyState where Actions == EmptyView {
    init(_ title: String, message: String) {
        self.init(title, message: message) { EmptyView() }
    }
}

#Preview("Notices") {
    VStack(alignment: .leading, spacing: Space.s4) {
        StaleLine("today", savedAt: .now.addingTimeInterval(-3 * 3600))
        StaleLine("gear", savedAt: .now.addingTimeInterval(-2 * 86_400), note: "Changes need the Mac Mini.")
        Rule()
        EmptyState("No activities yet", message: "Connect Wahoo and Whoop, or import your Strava archive, and every ride and lift lands here on its own.") {
            Button("Set up imports") {}.buttonStyle(.standard)
        }
        EmptyState("Nothing in this filter", message: "Try another filter.")
    }
    .padding(Space.gutter)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.bg)
}
