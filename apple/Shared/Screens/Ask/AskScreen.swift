import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Questions about rides, lifting, recovery and gear, answered by Outpost's
/// model from the athlete's own data. Shown only when /v1/me says a model is
/// there; without one it says so calmly and points at the screens that hold
/// the numbers. Port of Ask.svelte.
///
/// Works without a `Navigator` too (a window of its own on the Mac): the
/// links elsewhere then don't show.
struct AskScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav: Navigator?

    @State private var convo = AskConversation.shared
    /// /v1/me was asked and didn't answer; nil until it's been asked.
    @State private var checked = false
    @FocusState private var focused: Bool
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// The box takes focus on arrival only where a keyboard is likely (the
    /// Mac, an iPad in regular width); on an iPhone the keyboard would hide
    /// the examples before they're read.
    private var focusOnAppear: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        true
        #endif
    }

    static let examples = [
        "How has my threshold moved since June?",
        "How did I sleep this week?",
        "Which parts on my bike are due?",
    ]

    /// nil while /v1/me is still to answer.
    private var on: Bool? {
        if let me = app.me { return me.ai == true }
        return checked ? false : nil
    }

    var body: some View {
        Group {
            switch on {
            case true?: conversation
            case false?: unavailable
            case nil:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.bg)
            }
        }
        .navigationTitle("Ask")
        .toolbar {
            if on == true, !convo.turns.isEmpty, convo.asking == nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Start over", systemImage: "arrow.counterclockwise") {
                        convo.clear()
                        focused = true
                    }
                    .help("Clear the conversation")
                }
            }
        }
        .task {
            if app.me == nil { await app.refreshMe() }
            checked = true
        }
    }

    // MARK: Without a model

    private var unavailable: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                Text("Asking needs an AI model from Outpost, and none is available right now.")
                    .font(.bodyText)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                // Not a dead end: the numbers a question would reach are a tap away.
                if let nav {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Button("Fitness and lift PRs in Trends") { nav.open(.trends) }
                        Button("Rides and sessions in Activities") { nav.open(.activities) }
                    }
                    .buttonStyle(.standard)
                }
            }
            .frame(maxWidth: PageWidth.narrow, alignment: .leading)
            .padding(.horizontal, Space.gutter)
            .padding(.top, Space.s2)
            .frame(maxWidth: .infinity)
        }
        .background(.bg)
        .refreshable { await app.refreshMe() }
    }

    // MARK: The conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s5) {
                    Text("Questions about your rides, lifting, recovery and gear, answered from your own data.")
                        .font(.bodyText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if convo.turns.isEmpty && convo.asking == nil {
                        examples
                    }
                    ForEach(Array(convo.turns.enumerated()), id: \.offset) { _, turn in
                        AskTurnView(turn: turn)
                    }
                    if let q = convo.asking {
                        AskWaitingView(question: q, since: convo.askedAt ?? .now) { convo.cancel() }
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .frame(maxWidth: PageWidth.narrow, alignment: .leading)
                .padding(.horizontal, Space.gutter)
                .padding(.top, Space.s2)
                .padding(.bottom, Space.s4)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AskComposer(convo: convo, focused: $focused) { submit() }
            }
            .onChange(of: convo.turns.count) { scrollDown(proxy) }
            .onChange(of: convo.asking) { scrollDown(proxy) }
        }
        .onAppear {
            if focusOnAppear { focused = true }
            #if DEBUG
            // DOMESTIQUE_DEBUG_ASK asks a question at launch, for a headless
            // simulator that can't type.
            if let q = ProcessInfo.processInfo.environment["DOMESTIQUE_DEBUG_ASK"], convo.turns.isEmpty, convo.asking == nil {
                convo.draft = q
                submit()
            }
            #endif
        }
        .sensoryFeedback(.success, trigger: convo.turns.count) { old, new in new > old }
        .sensoryFeedback(.error, trigger: convo.error) { _, new in new != nil }
    }

    private static let bottom = "bottom"

    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(Motion.enter) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ForEach(Self.examples, id: \.self) { q in
                Button {
                    convo.prefill(q)
                    focused = true
                } label: {
                    Text(q)
                        .font(.bodyText)
                        .foregroundStyle(.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: Tap.min, alignment: .leading)
                        .padding(.horizontal, Space.s3)
                        .padding(.vertical, Space.s1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AskExampleStyle())
                .accessibilityHint("Puts this question in the box.")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Examples")
    }

    private func submit() {
        guard convo.canSubmit else { return }
        convo.submit(api: app.api)
    }
}
