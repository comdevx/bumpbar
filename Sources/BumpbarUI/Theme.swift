import SwiftUI
import AppKit

/// Colors taken from the approved mockup's computed styles (menu.html).
public struct Theme: Sendable {
    public let fg: Color
    public let fg2: Color
    public let sep: Color
    public let btnBg: Color
    public let chipBg: Color
    public let rowHover: Color
    public let popBg: Color
    public let windowBg: Color
    public let boxBg: Color
    public let boxSep: Color
    public let titleFg: Color
    public let sectionFg: Color
    public let fieldBg: Color
    public let fieldRing: Color
    public let logBodyBg: Color
    public let logError: Color
    public let logHighlight: Color
    public let accent = Color(red: 10 / 255, green: 132 / 255, blue: 1)
    public let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)
    public let red = Color(red: 1, green: 69 / 255, blue: 58 / 255)
    public let green = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)

    private static func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }

    public init(scheme: ColorScheme) {
        if scheme == .dark {
            fg = Self.c(245, 245, 247); fg2 = Self.c(152, 152, 157)
            sep = Self.c(255, 255, 255, 0.10); btnBg = Self.c(255, 255, 255, 0.10)
            chipBg = Self.c(255, 255, 255, 0.10); rowHover = Self.c(255, 255, 255, 0.06)
            popBg = Self.c(40, 40, 44, 0.96)
            windowBg = Self.c(40, 40, 44); boxBg = Self.c(58, 58, 62); boxSep = Self.c(255, 255, 255, 0.10)
            titleFg = Self.c(200, 200, 205); sectionFg = Self.c(152, 152, 157)
            fieldBg = Self.c(30, 30, 32); fieldRing = Self.c(255, 255, 255, 0.25)
            logBodyBg = Self.c(30, 30, 32); logError = Self.c(255, 105, 97); logHighlight = Self.c(255, 214, 10, 0.30)
        } else {
            fg = Self.c(29, 29, 31); fg2 = Self.c(110, 110, 115)
            sep = Self.c(0, 0, 0, 0.10); btnBg = Self.c(0, 0, 0, 0.06)
            chipBg = Self.c(0, 0, 0, 0.06); rowHover = Self.c(0, 0, 0, 0.05)
            popBg = Self.c(242, 242, 245, 0.96)
            windowBg = Self.c(236, 236, 236); boxBg = Self.c(255, 255, 255); boxSep = Self.c(0, 0, 0, 0.08)
            titleFg = Self.c(74, 74, 79); sectionFg = Self.c(110, 110, 115)
            fieldBg = Self.c(255, 255, 255); fieldRing = Self.c(0, 0, 0, 0.20)
            logBodyBg = Self.c(255, 255, 255); logError = Self.c(215, 0, 21); logHighlight = Self.c(255, 214, 10, 0.35)
        }
    }
}

private struct SolidChromeKey: EnvironmentKey { static let defaultValue = false }
private struct SnapshotModeKey: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    /// Tests only: `ImageRenderer` cannot draw materials/vibrancy, so the popover and windows paint the
    /// mockup's flattened background color. In the app this stays false and the window's own
    /// material shows through.
    var solidChrome: Bool {
        get { self[SolidChromeKey.self] }
        set { self[SolidChromeKey.self] = newValue }
    }
    /// Tests only: AppKit-backed controls (`TextField`, `SecureField`) do not render in `ImageRenderer`;
    /// in snapshot mode they are replaced by a `Text` with identical frame and padding.
    var snapshotMode: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}

/// Line heights of the mockup (CSS `line-height`), applied as fixed frames so text boxes match.
enum Metric {
    static func lh(_ size: CGFloat) -> CGFloat { (size * 1.3 * 100).rounded() / 100 }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// Menlo: what the mockup's `ui-monospace, "SF Mono", Menlo` stack resolves to in Chrome on this Mac.
    static func mono(_ size: CGFloat) -> Font { .custom("Menlo", size: size) }
}

extension View {
    /// One text line with the mockup's line height, single line, tail truncation.
    func line(_ height: CGFloat) -> some View {
        lineLimit(1).frame(height: height)
    }
}
