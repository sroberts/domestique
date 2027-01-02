import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// How worn: a thin bar, dust while fine, amber when soon, red when due.
/// Due is routine upkeep, so it's the warning red, never a fill.
struct WearMeter: View {
    let status: GearStatus
    let wear: Double?

    var body: some View {
        let share = min(1, max(0, wear ?? 0))
        Rectangle()
            .fill(Color.line)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Rectangle()
                        .fill(Self.color(status))
                        .frame(width: g.size.width * share)
                }
            }
            .clipShape(.rect(cornerRadius: 2))
            .accessibilityHidden(true)
    }

    static func color(_ s: GearStatus) -> Color {
        switch s {
        case .soon: .zone4
        case .due: .danger
        default: .inkMuted
        }
    }
}

/// The status line's ink: muted while fine.
private func statusInk(_ s: GearStatus) -> Color {
    switch s {
    case .soon: .zone4
    case .due: .dangerInk
    default: .inkMuted
    }
}

/// A bike's name and totals at the top of its section.
struct BikeHeader: View {
    let bike: BikeView

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(bike.name)
                    .font(.lead)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                if bike.retired {
                    Text("Retired").font(.tag).foregroundStyle(.inkMuted)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s3) { figures }
                VStack(alignment: .leading, spacing: Space.s1) { figures }
            }
            let line = [GearText.rides(bike.rides), GearText.defaults(bike)].filter { !$0.isEmpty }.joined(separator: " · ")
            Text(line)
                .font(.smallText)
                .foregroundStyle(.inkMuted)
        }
        .padding(.vertical, Space.s2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private var figures: some View {
        figure(GearLogic.kmWhole(bike.distanceM), "km")
        figure(GearText.hours(bike.movingS), "h")
    }

    private func figure(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Text(value).font(.stat).foregroundStyle(.ink)
            Text(unit).font(.label).foregroundStyle(.inkMuted)
        }
    }

    private var spoken: String {
        var parts = [bike.name]
        if bike.retired { parts.append("retired") }
        parts.append("\(GearLogic.kmWhole(bike.distanceM)) kilometres, \(GearText.hours(bike.movingS)) hours, \(GearText.rides(bike.rides))")
        let d = GearText.defaults(bike)
        if !d.isEmpty { parts.append(d) }
        return parts.joined(separator: ", ")
    }
}

/// A fitted part: its name, distance against its target, wear and what's
/// left. `replace` shows the row's Replace button, for soon and due.
struct ComponentRow: View {
    let part: ComponentView
    /// Opens the part's editor; nil while gear can't be changed.
    let edit: (() -> Void)?
    let replace: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RowLayout.outer(typeSize) {
            RowTap(edit) { info }
            if let replace {
                Button("Replace", action: replace)
                    .buttonStyle(.standard)
                    .accessibilityLabel("Replace \(part.label)")
            }
        }
        .padding(.vertical, Space.s2)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            RowLayout.inner(typeSize) {
                nameText
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                distance
            }
            if part.replaceAtM > 0 {
                WearMeter(status: part.status, wear: part.wear)
                    .padding(.vertical, Space.s1)
            }
            Text(GearText.partStatus(part))
                .font(part.status == .ok ? .smallText : .smallStrong)
                .foregroundStyle(statusInk(part.status))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.label)
        .accessibilityValue(spokenValue)
    }

    private var nameText: Text {
        let kind = GearText.kind(part.kind)
        if !part.name.isEmpty && part.label != kind {
            let name = Text(part.label).font(.bodyStrong).foregroundStyle(.ink)
            let what = Text(" · \(kind)").font(.bodyText).foregroundStyle(.inkMuted)
            return Text("\(name)\(what)")
        }
        return Text(part.label).font(.bodyStrong).foregroundStyle(.ink)
    }

    private var distance: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Text(GearLogic.kmWhole(part.distanceM)).font(.figure).foregroundStyle(.ink)
            if part.replaceAtM > 0 {
                Text("of \(GearLogic.kmWhole(part.replaceAtM))").font(.smallText).foregroundStyle(.inkMuted)
            }
            Text("km").font(.smallText).foregroundStyle(.inkMuted)
        }
        .lineLimit(1)
        .layoutPriority(1)
    }

    private var spokenValue: String {
        var s = "\(GearLogic.kmWhole(part.distanceM)) km"
        if part.replaceAtM > 0 { s += " of \(GearLogic.kmWhole(part.replaceAtM))" }
        return "\(s). \(GearText.partStatus(part))"
    }
}

/// A part that came off: when it was on and how far it went.
struct HistoryRow: View {
    let part: ComponentView

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { content }
            VStack(alignment: .leading, spacing: Space.s1) { content }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        Text(part.label).font(.smallText).foregroundStyle(.ink)
        Spacer(minLength: Space.s2)
        Text("\(Format.day(part.installedAt)) – \(part.removedAt.map { Format.day($0) } ?? "") · \(GearLogic.kmWhole(part.distanceM)) km")
            .font(.monoSmall)
            .foregroundStyle(.inkMuted)
    }
}

/// A sensor: hours on this battery against its life, and since when.
struct SensorRow: View {
    let sensor: SensorView
    let edit: (() -> Void)?
    let newBattery: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RowLayout.outer(typeSize) {
            RowTap(edit) { info }
            if let newBattery {
                Button("New battery", action: newBattery)
                    .buttonStyle(.standard)
                    .accessibilityLabel("New battery for \(sensor.name)")
            }
        }
        .padding(.vertical, Space.s2)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            RowLayout.inner(typeSize) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text(sensor.name).font(.bodyStrong).foregroundStyle(.ink)
                    if sensor.retired { Text("Retired").font(.tag).foregroundStyle(.inkMuted) }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    Text(GearText.hours(sensor.usedS)).font(.figure).foregroundStyle(.ink)
                    Text("of \(Format.thousands(sensor.batteryLifeH)) h").font(.smallText).foregroundStyle(.inkMuted)
                }
                .lineLimit(1)
                .layoutPriority(1)
            }
            WearMeter(status: sensor.status, wear: sensor.wear)
                .padding(.vertical, Space.s1)
            Text("\(GearText.sensorStatus(sensor)) · battery since \(Format.day(sensor.batteryAt))")
                .font(sensor.status == .ok ? .smallText : .smallStrong)
                .foregroundStyle(statusInk(sensor.status))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sensor.retired ? "\(sensor.name), retired" : sensor.name)
        .accessibilityValue("\(GearText.hours(sensor.usedS)) of \(Format.thousands(sensor.batteryLifeH)) hours. \(GearText.sensorStatus(sensor)), battery since \(Format.day(sensor.batteryAt))")
    }
}

/// Rows side by side at reading sizes, stacked at the accessibility ones,
/// so the figures and the button never squeeze the name.
private enum RowLayout {
    static func outer<C: View>(_ size: DynamicTypeSize, @ViewBuilder _ content: () -> C) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.s3))
        return layout(content)
    }

    static func inner<C: View>(_ size: DynamicTypeSize, @ViewBuilder _ content: () -> C) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s1))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s3))
        return layout(content)
    }
}

/// A row's main part as a button that opens its editor, or plain text when
/// there's no editing (a saved copy, offline).
struct RowTap<Label: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let label: Label

    init(_ action: (() -> Void)?, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    var body: some View {
        if let action {
            Button(action: action) {
                label.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .rowHover()
            .accessibilityHint("Edit")
        } else {
            label.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
