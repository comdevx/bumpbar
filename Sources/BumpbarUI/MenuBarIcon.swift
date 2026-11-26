import SwiftUI

/// Label of the `MenuBarExtra`: arrow-down circle plus the count; a spinner while checking or updating.
public struct MenuBarIconView: View {
    public let state: MenuBarIconState
    public var badge: String?
    /// The popover is open (the system highlights the item).
    public var active = false
    public var foreground: Color?
    @Environment(\.colorScheme) private var scheme

    public init(state: MenuBarIconState, badge: String? = nil, active: Bool = false, foreground: Color? = nil) {
        self.state = state; self.badge = badge; self.active = active; self.foreground = foreground
    }

    public var body: some View {
        HStack(spacing: 3) {
            switch state {
            case .busy: SpinnerArc(size: 16, lineWidth: 1.6)
            default: Image(systemName: "arrow.down.circle").font(.system(size: 14, weight: .regular)).frame(width: 16, height: 16)
            }
            if let badge {
                Text(badge).font(.ui(12, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
            }
        }
        .foregroundStyle(foreground ?? (scheme == .dark ? Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255) : Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)))
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(active ? (scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)) : .clear, in: RoundedRectangle(cornerRadius: 4))
        .opacity(state == .none ? 0.55 : 1)
    }
}

/// Frame 7 and the badge strip of frame 9, rendered from the real label view (tests and previews).
public struct MenuBarIconGallery: View {
    public init() {}

    private func bar(dark: Bool, width: CGFloat, state: MenuBarIconState, active: Bool = false, justify: Alignment = .trailing, keys: Bool = false) -> some View {
        let bg = dark ? Color(.sRGB, red: 30 / 255, green: 30 / 255, blue: 32 / 255, opacity: 0.92) : Color(.sRGB, red: 246 / 255, green: 246 / 255, blue: 246 / 255, opacity: 0.92)
        return Group {
            if keys {
                MenuBarIconView(state: state, badge: MenuBarIconState.badgeText(for: 14), active: active).measured("mb-badge")
            } else {
                MenuBarIconView(state: state, badge: { if case .count(let n) = state { MenuBarIconState.badgeText(for: n) } else { nil } }(), active: active)
            }
        }
        .padding(.horizontal, justify == .trailing ? 10 : 0)
        .frame(width: width, height: 24, alignment: justify)
        .background(bg, in: RoundedRectangle(cornerRadius: 6))
        .environment(\.colorScheme, dark ? .dark : .light)
        .modifier(IfKey(on: keys, keys: ["bar"]))
    }

    private func cell(_ caption: String, dark: Bool, state: MenuBarIconState, active: Bool = false) -> some View {
        VStack(spacing: 4) {
            bar(dark: dark, width: 80, state: state, active: active, justify: .center)
            Text(caption).font(.ui(10)).foregroundStyle(Color(red: 0xa8 / 255, green: 0xad / 255, blue: 0xb5 / 255)).line(12).fixedSize()
        }
    }

    private func rowOf(dark: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            cell("No updates", dark: dark, state: .none)
            cell("Updates", dark: dark, state: .count(14))
            cell("Checking / updating", dark: dark, state: .busy)
            cell("Window open", dark: dark, state: .count(14), active: true)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bar(dark: false, width: 360, state: .count(14), keys: true)
            rowOf(dark: false)
            rowOf(dark: true)
        }
    }
}

/// Badge strip under frame 9: 37 and the "99+" cap.
public struct MenuBarBadgeDemo: View {
    public init() {}
    public var body: some View {
        HStack(spacing: 14) {
            ForEach([(37, "37 updates"), (100, "100 or more")], id: \.0) { n, caption in
                VStack(spacing: 4) {
                    MenuBarIconView(state: .count(n), badge: MenuBarIconState.badgeText(for: n))
                        .frame(width: 80, height: 24)
                        .background(Color(.sRGB, red: 246 / 255, green: 246 / 255, blue: 246 / 255, opacity: 0.92), in: RoundedRectangle(cornerRadius: 6))
                    Text(caption).font(.ui(10)).foregroundStyle(Color(red: 0xa8 / 255, green: 0xad / 255, blue: 0xb5 / 255)).line(12).fixedSize()
                }
            }
        }
        .environment(\.colorScheme, .light)
    }
}
