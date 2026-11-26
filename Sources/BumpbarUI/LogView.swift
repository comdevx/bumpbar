import SwiftUI

public struct LogView: View {
    public let content: LogContent
    public var onCopyLog: () -> Void = {}
    public var onCopyCommand: () -> Void = {}
    public var onReveal: () -> Void = {}
    public var onRetry: () -> Void = {}
    @State private var filter: String
    @State private var errorsOnly: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.snapshotMode) private var snapshot

    public init(content: LogContent, filter: String = "", errorsOnly: Bool = false,
                onCopyLog: @escaping () -> Void = {}, onCopyCommand: @escaping () -> Void = {},
                onReveal: @escaping () -> Void = {}, onRetry: @escaping () -> Void = {}) {
        self.content = content
        _filter = State(initialValue: filter); _errorsOnly = State(initialValue: errorsOnly)
        self.onCopyLog = onCopyLog; self.onCopyCommand = onCopyCommand; self.onReveal = onReveal; self.onRetry = onRetry
    }

    private var t: Theme { Theme(scheme: scheme) }

    public var body: some View {
        VStack(spacing: 0) {
            meta.padding(.vertical, 12)
            findBar
            logBody
            footer
        }
        .frame(width: 640)
    }

    private var meta: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
            metaRow("Source") { value(content.source) }
            metaRow("Command") { value(content.command).measured("log-cmd", fontSize: 11.5) }
            metaRow("Started") { value(content.started) }
            metaRow("Result") {
                Text(content.result).font(.ui(11.5, content.isFailure ? .semibold : .regular))
                    .foregroundStyle(content.isFailure ? t.logError : t.fg).line(13).fixedSize()
                    .measured("log-result", fontSize: 11.5)
                    .frame(height: 15, alignment: .top)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Separator(color: t.boxSep) }
        .measured("log-meta")
    }

    private func metaRow<V: View>(_ label: String, @ViewBuilder _ v: () -> V) -> some View {
        GridRow {
            Text(label).font(.ui(12)).foregroundStyle(t.fg2).line(15).fixedSize()
            v()
        }
    }

    private func value(_ s: String) -> some View {
        Text(s).font(.mono(11.5)).foregroundStyle(t.fg).line(15)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            Group {
                if snapshot {
                    Text(filter.isEmpty ? "Filter" : filter).font(.ui(12)).foregroundStyle(t.fg2).line(15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Filter", text: $filter).textFieldStyle(.plain).font(.ui(12)).frame(height: 15)
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 8)
            .background(t.fieldBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.fieldRing, lineWidth: 0.5))
            Button { errorsOnly.toggle() } label: {
                HStack(spacing: 5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3).fill(errorsOnly ? t.accent : t.fieldBg)
                        if !errorsOnly { RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.35), lineWidth: 0.5) }
                        if errorsOnly { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) }
                    }
                    .frame(width: 13, height: 13)
                    Text("Errors only").font(.ui(12)).foregroundStyle(t.fg).line(15).fixedSize()
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6).padding(.horizontal, 12)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Separator(color: t.boxSep) }
    }

    private static let lineSpacing: CGFloat = {
        let f = (NSFont(name: "Menlo", size: 11) ?? NSFont.monospacedSystemFont(ofSize: 11, weight: .regular))
        return max(0, 16.5 - NSLayoutManager().defaultLineHeight(for: f))
    }()

    private var logBody: some View {
        let lines = content.visibleLines(filter: filter, errorsOnly: errorsOnly)
        let firstError = content.firstErrorID
        let column = VStack(alignment: .leading, spacing: Self.lineSpacing) {
            ForEach(lines) { line in
                Text(line.text.isEmpty ? " " : line.text)
                    .font(.mono(11))
                    .foregroundStyle(line.kind == .error ? t.logError : (line.kind == .command ? t.fg2 : t.fg))
                    .background(line.id == firstError ? t.logHighlight : .clear)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(line.id)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        return Group {
            if snapshot {
                column.frame(height: 300, alignment: .top).clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView { column }
                        .onAppear { if let firstError { proxy.scrollTo(firstError, anchor: .center) } }
                }
                .frame(height: 300)
            }
        }
        .background(t.logBodyBg)
        .measured("log-body", fontSize: 11)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            PillButton(title: "Copy log", kind: .outlined, lineHeight: 15) { onCopyLog() }.measured("log-copy", fontSize: 12)
            PillButton(title: "Copy command", kind: .outlined, lineHeight: 15) { onCopyCommand() }.measured("log-copy-cmd", fontSize: 12)
            PillButton(title: "Show in Finder", kind: .outlined, lineHeight: 15) { onReveal() }.measured("log-reveal", fontSize: 12)
            Spacer(minLength: 0)
            PrimaryButton(title: "Retry", lineHeight: 16) { onRetry() }.measured("log-retry", fontSize: 13)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .padding(.top, 1)
        .overlay(alignment: .top) { Separator(color: t.boxSep) }
        .measured("log-actions")
    }
}
