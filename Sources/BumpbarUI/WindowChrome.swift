import SwiftUI

/// Backdrop of the mockup page behind every frame (`body` background).
public let mockupPageColor = Color(.sRGB, red: 0x2b / 255, green: 0x2f / 255, blue: 0x36 / 255, opacity: 1)

/// Title bar drawn by the mockup (traffic lights and title). The real windows have the system title bar,
/// so this wrapper is used only to render the settings and log frames for the fidelity gate and previews.
public struct MockWindowChrome<Content: View>: View {
    let title: String
    let titleKeys: [String]
    let radius: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    public init(title: String, titleKeys: [String] = ["title"], radius: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.title = title; self.titleKeys = titleKeys; self.radius = radius; self.content = content()
    }

    public var body: some View {
        let t = Theme(scheme: scheme)
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0x5f / 255, blue: 0x57 / 255), Color(red: 1, green: 0xbc / 255, blue: 0x2e / 255), Color(red: 0x28 / 255, green: 0xc8 / 255, blue: 0x40 / 255)], id: \.self) {
                        Circle().fill($0).frame(width: 12, height: 12)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                Text(title).font(.ui(13, .semibold)).foregroundStyle(t.titleFg).line(16)
                    .frame(maxWidth: .infinity)
                    .modifier(MeasuredModifier(keys: titleKeys, fontSize: 13))
            }
            .frame(height: 28)
            .measured("titlebar")
            content
        }
        .background(t.windowBg)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .measured("win")
    }
}
