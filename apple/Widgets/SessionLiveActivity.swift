import ActivityKit
import AppIntents
import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import WidgetKit

/// The open lifting session on the Lock Screen and in the Dynamic Island:
/// the exercise, set n of m and its target, the rest running down, live
/// heart rate when the band streams it, and the moment's one action (Set
/// done, or Skip rest). Once rest runs out the activity goes stale and says
/// so; the app's chime and haptic have already called it.
struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            SessionLockScreen(state: context.state, stale: context.isStale)
                .activityBackgroundTint(.bg)
                .activitySystemActionForegroundColor(.ink)
                .widgetURL(Route.session(id: context.state.sessionID).url)
        } dynamicIsland: { context in
            let s = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.setLabel).dataLabel().lineLimit(1)
                        Text(s.exerciseName)
                            .font(.sans(16, relativeTo: .headline, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.leading, Space.s1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        if s.phase == .resting, !stale, let end = s.restEndsAt {
                            Text("Rest").dataLabel()
                            RestCountdown(end: end).font(.numeral(28, relativeTo: .title2, bold: true))
                        } else if let bpm = s.bpm {
                            HeartRate(bpm: bpm).font(.numeral(28, relativeTo: .title2, bold: true))
                        }
                    }
                    .padding(.trailing, Space.s1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: Space.s3) {
                        Text(s.allSetsIn ? s.targetText : (s.phase == .resting ? "Next: \(s.targetText)" : s.targetText))
                            .font(.numeral(24, relativeTo: .title3))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        StepButton(state: s, stale: stale)
                            .frame(maxWidth: 160)
                    }
                    .padding(.horizontal, Space.s1)
                }
            } compactLeading: {
                Image(systemName: "dumbbell.fill")
                    .foregroundStyle(.sportStrength)
                    .accessibilityLabel(s.title)
            } compactTrailing: {
                if s.phase == .resting, !stale, let end = s.restEndsAt {
                    RestCountdown(end: end)
                        .font(.numeral(16, relativeTo: .body, bold: true))
                        .frame(maxWidth: 48)
                } else {
                    Text("\(min(s.setIndex + 1, s.setCount))/\(s.setCount)")
                        .font(.numeral(16, relativeTo: .body, bold: true))
                        .accessibilityLabel(s.setLabel)
                }
            } minimal: {
                if s.phase == .resting, !stale, let end = s.restEndsAt {
                    RestCountdown(end: end)
                        .font(.numeral(13, relativeTo: .caption, bold: true))
                        .frame(maxWidth: 36)
                } else {
                    Image(systemName: "dumbbell.fill")
                        .foregroundStyle(.sportStrength)
                        .accessibilityLabel(s.title)
                }
            }
            .widgetURL(Route.session(id: s.sessionID).url)
            .keylineTint(.sportStrength)
        }
    }
}

/// The Lock Screen banner: what's next on the left, the clock or heart rate
/// on the right, the one action under them.
struct SessionLockScreen: View {
    let state: SessionLiveState
    let stale: Bool

    private var resting: Bool { state.phase == .resting && !state.allSetsIn }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(state.allSetsIn ? state.title : "\(state.title) · \(state.setLabel)")
                    .dataLabel()
                    .lineLimit(1)
                Spacer(minLength: Space.s2)
                if let bpm = state.bpm {
                    HeartRate(bpm: bpm).font(.numeral(18, relativeTo: .headline, bold: true))
                }
            }
            HStack(alignment: .lastTextBaseline, spacing: Space.s3) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.exerciseName)
                        .font(.sans(18, relativeTo: .title3, weight: .semibold))
                        .foregroundStyle(.ink)
                        .lineLimit(1)
                    Text(resting ? "Next: \(state.targetText)" : state.targetText)
                        .font(.numeral(26, relativeTo: .title2))
                        .foregroundStyle(.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if resting, let end = state.restEndsAt {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(stale ? "Rest over" : "Rest").dataLabel(stale ? Color.signalInk : .inkMuted)
                        if !stale {
                            RestCountdown(end: end)
                                .font(.numeral(40, relativeTo: .largeTitle, bold: true))
                                .foregroundStyle(.ink)
                        }
                    }
                }
            }
            StepButton(state: state, stale: stale)
        }
        .padding(Space.s4)
        .accessibilityElement(children: .contain)
    }
}

/// The rest running down to `end`; never a range that runs backwards.
struct RestCountdown: View {
    let end: Date

    var body: some View {
        Text(timerInterval: min(Date(), end)...end, countsDown: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
    }
}

struct HeartRate: View {
    let bpm: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(.stop)
            Text("\(bpm)")
        }
        .foregroundStyle(.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bpm) beats per minute")
    }
}

/// Set done while lifting, Skip rest while resting (Start set once rest is
/// over), nothing once every set is in: Finish is the app's.
struct StepButton: View {
    let state: SessionLiveState
    let stale: Bool

    var body: some View {
        if state.allSetsIn {
            Text("All sets in. Finish in Domestique.")
                .font(.sans(14, relativeTo: .subheadline))
                .foregroundStyle(.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if state.phase == .resting {
            Button(intent: SkipRestIntent(sessionID: state.sessionID)) {
                Text(stale ? "Start set" : "Skip rest")
            }
            .buttonStyle(ActivityButtonStyle(fill: .go, ink: .onGo))
        } else {
            Button(intent: SetDoneIntent(sessionID: state.sessionID)) {
                Text("Set done")
            }
            .buttonStyle(ActivityButtonStyle(fill: .stop, ink: .onStop))
            .accessibilityHint("Logs \(state.setLabel.lowercased()), \(state.targetText).")
        }
    }
}

/// DESIGN.md's go and stop buttons, cut down to the banner's height.
struct ActivityButtonStyle: ButtonStyle {
    let fill: Color
    let ink: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sans(16, relativeTo: .headline, weight: .bold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: Tap.min)
            .background(fill.opacity(configuration.isPressed ? 0.85 : 1), in: .rect(cornerRadius: Radius.m))
            .contentShape(.rect(cornerRadius: Radius.m))
    }
}

#Preview("Lock Screen", as: .content, using: SessionActivityAttributes(sessionID: "s1")) {
    SessionLiveActivity()
} contentStates: {
    SessionLiveState(
        sessionID: "s1", title: "Lower A", exerciseName: "Back squat", setIndex: 2, setCount: 4, targetText: "6 × 100 kg",
        phase: .working, bpm: 128)
    SessionLiveState(
        sessionID: "s1", title: "Lower A", exerciseName: "Back squat", setIndex: 3, setCount: 4, targetText: "6 × 100 kg",
        phase: .resting, restEndsAt: .now.addingTimeInterval(90), bpm: 141)
}
