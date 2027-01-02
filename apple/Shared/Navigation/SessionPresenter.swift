import SwiftUI

/// Puts the live session on screen: over everything on iOS, so the tab bar
/// can't pull the athlete away mid-set; in its own window on the Mac.
struct SessionPresenter: ViewModifier {
    @Bindable var nav: Navigator
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $nav.session) { s in
            // A cover doesn't inherit the window's navigator; the summary needs it.
            NavigationStack { SessionScreen(id: s.id) }
                .environment(nav)
        }
        #else
        content.onChange(of: nav.session) { _, s in
            guard let s else { return }
            openWindow(id: SessionPresentation.windowID, value: s.id)
            nav.session = nil
        }
        #endif
    }
}

extension View {
    /// Presents `nav.session` whenever it's set.
    func sessionPresenter(_ nav: Navigator) -> some View {
        modifier(SessionPresenter(nav: nav))
    }
}
