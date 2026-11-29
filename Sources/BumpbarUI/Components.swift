import SwiftUI

struct SpinnerArc: View {
    var size: CGFloat
    var lineWidth: CGFloat
    @State private var angle = 0.0
    var body: some View {
        Circle().trim(from: 0, to: 0.75)
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .padding(lineWidth / 2)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(angle))
            .onAppear { withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { angle = 360 } }
    }
}

struct Separator: View {
    var color: Color
    var body: some View { color.frame(height: 1) }
}

/// Mockup button: `.btn` (tinted) and `.btn.ghost` (transparent, secondary text).
struct PillButton: View {
    enum Kind { case normal, ghost, bare, outlined }
    let title: String
    /// Another label this button shows at times: the button is as wide as the wider of the two, so it never resizes.
    var reserving: String?
    /// Label colour override (the green "Copied").
    var ink: Color?
    var kind: Kind = .normal
    var enabled = true
    /// CSS line height of the label; windows use `line-height: normal` (15 for 12 px), popovers 1.3.
    var lineHeight: CGFloat = Metric.lh(12)
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Theme(scheme: scheme)
        Button(action: action) {
            ZStack {
                if let reserving {
                    Text(reserving).font(.ui(12, .medium)).line(lineHeight).fixedSize().hidden().accessibilityHidden(true)
                }
                Text(title)
                    .font(.ui(12, .medium))
                    .foregroundStyle(ink ?? (kind == .ghost ? t.fg2 : t.fg))
                    .line(lineHeight)
                    .fixedSize()
            }
            .fixedSize()
            .padding(.horizontal, kind == .ghost ? 6 : 10)
            .padding(.vertical, 3)
            .background(kind == .normal ? t.btnBg : (kind == .outlined ? t.fieldBg : .clear), in: RoundedRectangle(cornerRadius: 6))
            .overlay { if kind == .outlined { RoundedRectangle(cornerRadius: 6).stroke(t.fieldRing, lineWidth: 0.5) } }
            .shadow(color: kind == .outlined ? .black.opacity(0.06) : .clear, radius: 0.5, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Theme(scheme: scheme)
        Button(action: action) {
            Text(title).font(.ui(11, .medium)).foregroundStyle(t.accent)
                .line(Metric.lh(11)).fixedSize()
                .padding(.horizontal, 4).padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}

struct PrimaryButton: View {
    let title: String
    var enabled = true
    /// Spinner before the title (a running action).
    var busy = false
    var fill: Color? = nil
    var verticalPadding: CGFloat = 4
    var horizontalPadding: CGFloat = 12
    var lineHeight: CGFloat = Metric.lh(13)
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Theme(scheme: scheme)
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { SpinnerArc(size: 12, lineWidth: 1.6) }
                Text(title).font(.ui(13, .medium)).line(lineHeight).fixedSize()
            }
                .foregroundStyle(.white)
                .padding(.horizontal, horizontalPadding).padding(.vertical, verticalPadding)
                .background(fill ?? t.accent, in: RoundedRectangle(cornerRadius: 6))
                .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// 32x18 switch of the mockup (the native macOS switch is 38x22).
struct PillToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let t = Theme(scheme: scheme)
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? t.accent : Color(red: 209 / 255, green: 209 / 255, blue: 214 / 255))
                Circle().fill(.white).frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .padding(2)
            }
            .frame(width: 32, height: 18)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
