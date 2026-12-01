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
    /// Result colors of the log window (Done, Warning).
    public let logOk: Color
    public let logWarn: Color
    /// Password panel (frame 8, light and dark).
    public let pwBg: Color
    public let pwTitle: Color
    public let pwText: Color
    public let pwFieldBg: Color
    public let pwFieldText: Color
    public let pwFieldRing: Color
    public let pwFieldBorder: Color
    public let pwUser: Color
    public let pwWrong: Color
    public let pwCancelBg: Color
    public let pwCancelText: Color
    /// Lock glyph on the white badge of the panel icon (same in both appearances).
    public let pwLockInk = Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)
    public let accent = Color(red: 10 / 255, green: 132 / 255, blue: 1)
    public let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)
    public let red = Color(red: 1, green: 69 / 255, blue: 58 / 255)
    public let green = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    /// Security fixes (frame 16): group title, HIGH capsule text (its own dark orange, readable on the tint) and the
    /// severity capsules of the inline details.
    public let securityTitle: Color
    public let highInk: Color
    public let sevCriticalBg: Color
    public let sevHighInk: Color
    public let sevHighBg: Color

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
            logOk = Self.c(48, 209, 88); logWarn = Self.c(255, 159, 10)
            pwBg = Self.c(40, 40, 44, 0.98); pwTitle = Self.c(245, 245, 247); pwText = Self.c(200, 200, 205)
            pwFieldBg = Self.c(30, 30, 32); pwFieldText = Self.c(245, 245, 247)
            pwFieldRing = Self.c(10, 132, 255, 0.55); pwFieldBorder = Self.c(255, 255, 255, 0.25)
            pwUser = Self.c(152, 152, 157); pwWrong = Self.c(255, 105, 97)
            pwCancelBg = Self.c(255, 255, 255, 0.12); pwCancelText = Self.c(245, 245, 247)
            securityTitle = Self.c(255, 105, 97); highInk = Self.c(255, 179, 64)
            sevCriticalBg = Self.c(255, 69, 58); sevHighInk = Self.c(255, 179, 64); sevHighBg = Self.c(255, 159, 10, 0.22)
        } else {
            fg = Self.c(29, 29, 31); fg2 = Self.c(110, 110, 115)
            sep = Self.c(0, 0, 0, 0.10); btnBg = Self.c(0, 0, 0, 0.06)
            chipBg = Self.c(0, 0, 0, 0.06); rowHover = Self.c(0, 0, 0, 0.05)
            popBg = Self.c(242, 242, 245, 0.96)
            windowBg = Self.c(236, 236, 236); boxBg = Self.c(255, 255, 255); boxSep = Self.c(0, 0, 0, 0.08)
            titleFg = Self.c(74, 74, 79); sectionFg = Self.c(110, 110, 115)
            fieldBg = Self.c(255, 255, 255); fieldRing = Self.c(0, 0, 0, 0.20)
            logBodyBg = Self.c(255, 255, 255); logError = Self.c(215, 0, 21); logHighlight = Self.c(255, 214, 10, 0.35)
            logOk = Self.c(36, 138, 61); logWarn = Self.c(201, 52, 0)
            pwBg = Self.c(236, 236, 236, 0.98); pwTitle = Self.c(29, 29, 31); pwText = Self.c(74, 74, 79)
            pwFieldBg = Self.c(255, 255, 255); pwFieldText = Self.c(29, 29, 31)
            pwFieldRing = Self.c(10, 132, 255, 0.45); pwFieldBorder = Self.c(0, 0, 0, 0.20)
            pwUser = Self.c(110, 110, 115); pwWrong = Self.c(255, 69, 58)
            pwCancelBg = Self.c(0, 0, 0, 0.08); pwCancelText = Self.c(29, 29, 31)
            securityTitle = Self.c(215, 0, 21); highInk = Self.c(160, 77, 0)
            sevCriticalBg = Self.c(215, 0, 21); sevHighInk = Self.c(201, 52, 0); sevHighBg = Self.c(255, 159, 10, 0.20)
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
