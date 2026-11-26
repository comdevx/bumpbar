import SwiftUI

/// Geometry capture for the fidelity gate: views tagged with `.measured("key")` report their frame in the
/// named coordinate space of the frame root. Inactive (no overhead) unless `measuring` is set.
public struct MeasureEntry: Equatable, Sendable {
    public let key: String
    public let rect: CGRect
    public let fontSize: CGFloat?
}

struct MeasureKey: PreferenceKey {
    static let defaultValue: [MeasureEntry] = []
    static func reduce(value: inout [MeasureEntry], nextValue: () -> [MeasureEntry]) { value += nextValue() }
}

public enum MeasureSpace { public static let name = "bumpbar.frame" }

private struct MeasuringKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var measuring: Bool {
        get { self[MeasuringKey.self] }
        set { self[MeasuringKey.self] = newValue }
    }
}

public final class MeasureCollector: @unchecked Sendable {
    public private(set) var entries: [MeasureEntry] = []
    public init() {}
    func store(_ e: [MeasureEntry]) { entries = e }
}

struct MeasuredModifier: ViewModifier {
    let keys: [String]
    let fontSize: CGFloat?
    @Environment(\.measuring) private var measuring

    func body(content: Content) -> some View {
        if measuring {
            content.background(GeometryReader { g in
                Color.clear.preference(
                    key: MeasureKey.self,
                    value: keys.map { MeasureEntry(key: $0, rect: g.frame(in: .named(MeasureSpace.name)), fontSize: fontSize) })
            })
        } else {
            content
        }
    }
}

public extension View {
    /// Tags this view with one or more fidelity keys (several when two mockup frames name the same element differently).
    func measured(_ keys: String..., fontSize: CGFloat? = nil) -> some View {
        modifier(MeasuredModifier(keys: keys, fontSize: fontSize))
    }

    /// Frame root of a rendered state: names the coordinate space and hands the collected frames to `collector`.
    func measureRoot(_ collector: MeasureCollector) -> some View {
        self
            .environment(\.measuring, true)
            .coordinateSpace(name: MeasureSpace.name)
            .overlayPreferenceValue(MeasureKey.self) { entries in
                // Evaluated during the render pass (onPreferenceChange does not fire under ImageRenderer).
                collector.store(entries)
                return Color.clear
            }
    }
}
