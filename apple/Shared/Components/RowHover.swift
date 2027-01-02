import SwiftUI

extension View {
    /// A tappable row or card lights up under the iPad pointer, as system
    /// list rows do. Plain-styled buttons get no hover of their own; the
    /// Mac shows the pointer over them, which is enough there.
    func rowHover() -> some View {
        #if os(iOS)
        hoverEffect(.highlight)
        #else
        self
        #endif
    }
}
