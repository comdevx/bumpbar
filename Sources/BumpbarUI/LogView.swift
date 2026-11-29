import SwiftUI

/// What the log window's footer offers for the shown attempt (frame 12).
public enum LogRetryState: Equatable, Sendable {
    /// "Retry" is enabled.
    case available
    /// A run of this item is going: disabled "Updating…" button with a spinner.
    case running
    /// A run or check is in progress: disabled "Retry" with "Another run is in progress."
    case blocked
    /// Nothing to retry (the attempt is Done); `previous` is the short result of the attempt before the retry.
    case hidden(previous: String?)
}

/// The log window's text copy buttons (frame 15B).
public enum LogCopyButton: Equatable, Sendable { case log, command }

public struct LogView: View {
    public let content: LogContent
    public var onCopyLog: () -> Void = {}
    public var onCopyCommand: () -> Void = {}
    public var onReveal: () -> Void = {}
    public var onRetry: () -> Void = {}
    public var retry: LogRetryState = .available
    /// The button that reads "Copied" right now.
    public var copied: LogCopyButton?
    @State private var filter: String
    @State private var errorsOnly: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.snapshotMode) private var snapshot

    public init(content: LogContent, filter: String = "", errorsOnly: Bool = false,
                onCopyLog: @escaping () -> Void = {}, onCopyCommand: @escaping () -> Void = {},
                onReveal: @escaping () -> Void = {}, onRetry: @escaping () -> Void = {}, retry: LogRetryState = .available, copied: LogCopyButton? = nil) {
        self.content = content; self.retry = retry; self.copied = copied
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
            metaRow("Result") { resultValue.frame(height: 15, alignment: .top) }
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Separator(color: t.boxSep) }
        .measured("log-meta")
    }

    @ViewBuilder private var resultValue: some View {
        if content.outcome == .running {
            HStack(spacing: 5) {
                SpinnerArc(size: 12, lineWidth: 1.6).foregroundStyle(t.fg2)
                Text(content.result).font(.ui(11.5)).foregroundStyle(t.fg2).line(13).fixedSize()
            }
            .measured("log-result", fontSize: 11.5)
        } else {
            let color: Color = switch content.outcome {
            case .done: t.logOk
            case .warning: t.logWarn
            default: content.isFailure ? t.logError : t.fg
            }
            let bold = content.isFailure || content.outcome == .done || content.outcome == .warning
            Text(content.result).font(.ui(11.5, bold ? .semibold : .regular))
                .foregroundStyle(color).line(13).fixedSize()
                .measured("log-result", fontSize: 11.5)
        }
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
                        // A running attempt: follow the newest output.
                        .onChange(of: content.lines.count) { _, _ in
                            if content.outcome == .running, let last = content.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                }
                .frame(height: 300)
            }
        }
        .background(t.logBodyBg)
        .measured("log-body", fontSize: 11)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            PillButton(title: copied == .log ? "Copied" : "Copy log", reserving: copied == .log ? "Copy log" : "Copied",
                       ink: copied == .log ? t.logOk : nil, kind: .outlined, lineHeight: 15) { onCopyLog() }.measured("log-copy", fontSize: 12)
            PillButton(title: copied == .command ? "Copied" : "Copy command", reserving: copied == .command ? "Copy command" : "Copied",
                       ink: copied == .command ? t.logOk : nil, kind: .outlined, lineHeight: 15) { onCopyCommand() }.measured("log-copy-cmd", fontSize: 12)
            PillButton(title: "Show in Finder", kind: .outlined, lineHeight: 15) { onReveal() }.measured("log-reveal", fontSize: 12)
            Spacer(minLength: 0)
            switch retry {
            case .available:
                PrimaryButton(title: "Retry", lineHeight: 16) { onRetry() }.measured("log-retry", fontSize: 13)
            case .running:
                PrimaryButton(title: "Updating…", enabled: false, busy: true, lineHeight: 16) {}.measured("log-retry", fontSize: 13)
            case .blocked:
                Text("Another run is in progress.").font(.ui(11.5)).foregroundStyle(t.fg2).line(14).fixedSize()
                    .measured("log-note", fontSize: 11.5)
                PrimaryButton(title: "Retry", enabled: false, lineHeight: 16) {}.measured("log-retry", fontSize: 13)
            case .hidden(let previous):
                if let previous {
                    Text("Previous attempt: \(previous)").font(.ui(11.5)).foregroundStyle(t.fg2).line(14).fixedSize()
                        .measured("log-note", fontSize: 11.5)
                }
            }
        }
        // The footer keeps the height of the Retry button in every state (no button when Done), so the window never resizes.
        .frame(minHeight: 24)
        .padding(.vertical, 10).padding(.horizontal, 12)
        .padding(.top, 1)
        .overlay(alignment: .top) { Separator(color: t.boxSep) }
        .measured("log-actions")
    }
}
