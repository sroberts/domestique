import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// System 1 thinks the last few mornings look like an illness coming on. A
/// gentle question, never a change to the day's call; dismissed for the day
/// with one tap.
struct RunDownCard: View {
    @Environment(AppModel.self) private var app
    let date: String
    let onDismiss: () -> Void

    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Feeling run down?")
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Your resting heart rate has been up and your HRV down for a few mornings, more than your training explains. If you're coming down with something, rest beats training.")
                .font(.bodyText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("I'm fine", action: dismiss)
                .buttonStyle(.quiet)
                .disabled(busy)
                .padding(.leading, -Space.s2)
            if !error.isEmpty {
                Text(error).font(.smallText).foregroundStyle(.dangerInk)
            }
        }
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
    }

    private func dismiss() {
        guard !busy else { return }
        busy = true
        error = ""
        let (api, date) = (app.api, date)
        Task {
            defer { busy = false }
            do {
                try await api.dismissRunDown(date: date)
                onDismiss()
            } catch {
                self.error = todayErrorText(error)
            }
        }
    }
}
