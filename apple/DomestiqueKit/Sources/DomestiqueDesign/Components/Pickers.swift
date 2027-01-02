import SwiftUI

// Two ways to choose one of a few, both drawn in Domestique's style but read
// by VoiceOver as a system picker (`accessibilityRepresentation`), so the
// choice is announced as one of a set. The system segmented control isn't
// used for the look: it is rounded and, on current SDKs, glass, where
// DESIGN.md wants a squared strip with a bone fill for the selection.

/// One choice in a picker.
public struct PickerOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let label: String

    public init(_ value: Value, _ label: String) {
        self.value = value
        self.label = label
    }

    public var id: Value { value }
}

// MARK: - Range picker

/// A joined strip of ranges or filters (Sleep's weeks, Trends' months, the
/// Activities filter, export presets, a ride's kind): 44 pt, one outline,
/// rules between, the selection filled bone.
public struct RangePicker<Value: Hashable>: View {
    /// The text size and ink of the options, per DESIGN.md.
    public enum Size: Sendable {
        /// Label size in dust: Sleep and Trends.
        case label
        /// Small in dust: the Activities filter and export presets.
        case small
        /// Body in bone: the ride sheet's Indoor / Outdoor.
        case body
    }

    private let title: String
    private let options: [PickerOption<Value>]
    @Binding private var selection: Value
    private let size: Size
    private let fill: Bool

    /// - Parameter fill: share the width equally (the Activities filter)
    ///   rather than hug the labels (Sleep's range).
    public init(_ title: String, selection: Binding<Value>, options: [PickerOption<Value>], size: Size = .label, fill: Bool = false) {
        self.title = title
        self._selection = selection
        self.options = options
        self.size = size
        self.fill = fill
    }

    public var body: some View {
        // Too many or too large to sit in a row (AX sizes): stack them.
        ViewThatFits(in: .horizontal) {
            strip(.horizontal)
            strip(.vertical)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options) { Text($0.label).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func strip(_ axis: Axis) -> some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                if index > 0 {
                    Rectangle()
                        .fill(.lineStrong)
                        .frame(width: axis == .horizontal ? RuleWidth.hairline : nil, height: axis == .vertical ? RuleWidth.hairline : nil)
                }
                RangeOption(label: option.label, selected: option.value == selection, size: size, grow: fill || axis == .vertical) {
                    selection = option.value
                }
            }
        }
        .fixedSize(horizontal: !fill && axis == .horizontal, vertical: true)
        .clipShape(.rect(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
    }
}

private struct RangeOption<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let selected: Bool
    let size: RangePicker<Value>.Size
    let grow: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(font)
                .lineLimit(1)
                .foregroundStyle(selected ? Color.bg : ink)
                .padding(.horizontal, size == .small ? Space.s2 : Space.s3)
                .frame(maxWidth: grow ? .infinity : nil, minHeight: Tap.min)
                .background(selected ? Color.ink : .clear)
                .contentShape(.rect)
        }
        .buttonStyle(PressBand())
        .animation(Motion.state(reduceMotion: reduceMotion), value: selected)
    }

    private var font: Font {
        switch size {
        case .label: .label
        case .small: .smallStrong
        case .body: .bodyStrong
        }
    }

    private var ink: Color { size == .body ? .ink : .inkMuted }
}

/// A faint band while pressed, nothing else.
struct PressBand: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(configuration.isPressed ? Color.bandActive : .clear)
    }
}

// MARK: - Segment picker

/// Separate 56 pt segments for choosing a view, such as Combined or one
/// recording on an activity. They wrap onto further rows rather than scroll.
public struct SegmentPicker<Value: Hashable>: View {
    private let title: String
    private let options: [PickerOption<Value>]
    @Binding private var selection: Value

    public init(_ title: String, selection: Binding<Value>, options: [PickerOption<Value>]) {
        self.title = title
        self._selection = selection
        self.options = options
    }

    public var body: some View {
        FlowLayout(spacing: Space.s2) {
            ForEach(options) { option in
                SegmentOption(label: option.label, selected: option.value == selection) {
                    selection = option.value
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options) { Text($0.label).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }
}

private struct SegmentOption: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(selected ? .smallStrong : .smallText)
                .foregroundStyle(selected ? Color.bg : .ink)
                .padding(.horizontal, Space.s3)
                .frame(minHeight: Tap.workout)
                .background(selected ? Color.ink : .surface, in: .rect(cornerRadius: Radius.m))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.m)
                        .strokeBorder(selected ? Color.ink : .lineStrong, lineWidth: RuleWidth.hairline)
                )
                .contentShape(.rect(cornerRadius: Radius.m))
        }
        .buttonStyle(PressBand())
        .animation(Motion.state(reduceMotion: reduceMotion), value: selected)
    }
}

/// Lays children out left to right, wrapping onto new rows.
public struct FlowLayout: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat = Space.s2) {
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let w = min(size.width, width)
            let needed = row.indices.isEmpty ? w : row.width + spacing + w
            if !row.indices.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? w : row.width + spacing + w
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

private struct PickerPreview: View {
    @State private var weeks = 4
    @State private var filter = "all"
    @State private var view = "combined"
    @State private var kind = "indoor"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s5) {
            RangePicker("Range", selection: $weeks, options: [.init(2, "2 wk"), .init(4, "4 wk"), .init(12, "12 wk"), .init(26, "26 wk")])
            RangePicker("Show", selection: $filter, options: [.init("all", "All"), .init("ride", "Rides"), .init("strength", "Lifts"), .init("other", "Other")], size: .small, fill: true)
            RangePicker("Kind", selection: $kind, options: [.init("indoor", "Indoor"), .init("outdoor", "Outdoor")], size: .body, fill: true)
            SegmentPicker("View", selection: $view, options: [.init("combined", "Combined"), .init("wahoo", "Wahoo ELEMNT"), .init("whoop", "Whoop"), .init("zwift", "Zwift")])
        }
        .padding(Space.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.bg)
    }
}

#Preview("Pickers") { PickerPreview() }
#Preview("Pickers, light") { PickerPreview().preferredColorScheme(.light) }
