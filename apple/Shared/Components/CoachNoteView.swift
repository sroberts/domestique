import DomestiqueDesign
import SwiftUI

/// A note written by Outpost's model in the directeur sportif's voice
/// (CoachNote.svelte). Quiet: body text on the raised surface, labelled so
/// it's never mistaken for a measured number.
struct CoachNoteView: View {
    private let text: String
    private let label: String

    /// - Parameter label: who or what it's from; Trends names the week.
    init(_ text: String, label: String = "From the team car") {
        self.text = text
        self.label = label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label)
                .dataLabel()
            Text(text)
                .font(.bodyText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, Space.s3)
        .padding(.horizontal, Space.s4)
        // About 68 characters of body text, like the PWA's measure.
        .frame(maxWidth: 620, alignment: .leading)
        .background(.surfaceRaised, in: .rect(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.line, lineWidth: RuleWidth.hairline))
        .accessibilityElement(children: .combine)
    }
}

#Preview("Coach note") {
    VStack(alignment: .leading, spacing: Space.s4) {
        CoachNoteView("Good session. The last two sets of squats crept into zone 4 and you took longer to come down after them, so keep tomorrow's ride easy and in zone 2.")
        CoachNoteView("A heavier week than the last three, mostly from Saturday's long ride. Recovery held up.", label: "Week of Mon 7 Dec")
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.bg)
}
