import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Which services recorded a workout (Sources.svelte): one small outlined tag
/// per service, each named once however many recordings it sent.
struct SourcesList: View {
    private let names: [String]

    /// - Parameter sources: the API's source keys ("wahoo", "whoop", "app"…).
    init(_ sources: [String]) {
        var seen = Set<String>()
        names = sources
            .map { Format.sourceLabel[$0] ?? $0 }
            .filter { seen.insert($0).inserted }
    }

    /// A list row's recordings.
    init(_ badges: [Badge]) {
        self.init(badges.map(\.source))
    }

    /// An activity's recordings.
    init(_ records: [SourceRecord]) {
        self.init(records.map(\.source))
    }

    var body: some View {
        FlowLayout(spacing: Space.s1) {
            ForEach(names, id: \.self) { name in
                Text(name)
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recorded by \(names.formatted(.list(type: .and)))")
    }
}

#Preview("Sources") {
    VStack(alignment: .leading, spacing: Space.s4) {
        SourcesList(["wahoo", "whoop", "whoop"])
        SourcesList(["app", "whoop", "strava", "zwift", "garmin", "upload", "something_new"])
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.bg)
}
