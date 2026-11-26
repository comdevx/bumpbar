import SwiftUI
import BumpbarCore

public struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var timePopover = false

    public init(model: AppModel) { self.model = model }

    private var t: Theme { Theme(scheme: scheme) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            section("General") {
                row("Open at login", hint: model.loginHint, last: true) {
                    toggle(Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                }
            }
            section("Checking") {
                row("Check daily at", minHeight: 37) { timeSelect }
                row("Notify when new updates appear", last: true) { toggle($model.notifyOnNew) }
            }
            section("Sources") {
                ForEach(Array(SourceToggle.allCases.enumerated()), id: \.element) { i, source in
                    row(source.title, hint: source == .appStore ? "(installs mas via Homebrew)" : nil, last: i == SourceToggle.allCases.count - 1) {
                        toggle(Binding(get: { model.isEnabled(source) }, set: { model.setEnabled(source, $0) }))
                    }
                }
            }
            section("Logs") {
                row(nil, last: true, content: {
                    PillButton(title: "Open folder", kind: .bare, lineHeight: 15) { model.openLogsFolder() }
                }, label: {
                    Text("~/Library/Logs/Bumpbar/").font(.mono(11)).foregroundStyle(t.fg2).line(13).fixedSize()
                        .measured("path", fontSize: 11)
                })
            }
        }
        .padding(.top, 6).padding(.horizontal, 20).padding(.bottom, 20)
        .frame(width: 460, alignment: .leading)
        .background(Color.clear)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ui(11, .semibold)).foregroundStyle(t.sectionFg).line(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .measured("section-title", fontSize: 11)
                .padding(.leading, 4).padding(.bottom, 6)
            VStack(spacing: 0, content: content)
                .background(t.boxBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                .measured("box")
        }
        .padding(.top, 14)
    }

    private func row<Control: View>(_ title: String, hint: String? = nil, last: Bool = false, minHeight: CGFloat = 36,
                                    @ViewBuilder content: () -> Control) -> some View {
        row(title as String?, hint: hint, last: last, minHeight: minHeight, content: content, label: { EmptyView() })
    }

    private func row<Control: View, Label: View>(_ title: String?, hint: String? = nil, last: Bool = false, minHeight: CGFloat = 36,
                                                 @ViewBuilder content: () -> Control, @ViewBuilder label: () -> Label) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                if let title {
                    Text(title).font(.ui(13)).foregroundStyle(t.fg).line(16).fixedSize()
                    if let hint {
                        Text(" ").font(.ui(13)).line(16)
                        Text(hint).font(.ui(11)).foregroundStyle(t.fg2).line(13).fixedSize().measured("hint", fontSize: 11)
                    }
                }
                label()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(IfKey(on: title != nil, keys: ["label"]))
            content()
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .frame(minHeight: minHeight)
        .overlay(alignment: .bottom) { if !last { Separator(color: t.boxSep) } }
        .measured("row")
    }

    private func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn).labelsHidden().toggleStyle(PillToggleStyle()).measured("toggle")
    }

    private var timeSelect: some View {
        Button { timePopover = true } label: {
            Text(String(format: "%02d:%02d", model.dailyTime.hour, model.dailyTime.minute))
                .font(.ui(13)).foregroundStyle(t.fg).line(16).fixedSize()
                .padding(.vertical, 2).padding(.leading, 8).padding(.trailing, 22)
                .background(t.fieldBg, in: RoundedRectangle(cornerRadius: 5))
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(Color(red: 0.33, green: 0.33, blue: 0.33)).padding(.trailing, 6)
                }
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.fieldRing, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.06), radius: 0.5, y: 1)
                .measured("select", fontSize: 13)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $timePopover, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<48, id: \.self) { i in
                        let h = i / 2, m = (i % 2) * 30
                        Button {
                            model.dailyTime = DailyTime(hour: h, minute: m)
                            timePopover = false
                        } label: {
                            Text(String(format: "%02d:%02d", h, m)).font(.ui(13)).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3).padding(.horizontal, 10).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(width: 90, height: 220)
        }
    }
}
