import SwiftUI
import AppKit
import BumpbarCore

/// State of one open password dialog. The typed text lives only here; it is cleared after use.
@MainActor
@Observable
public final class PasswordPromptModel {
    public let itemName: String
    public internal(set) var wrongPassword: Bool
    public let attempt: Int
    public let userName: String
    public let detail: String
    public var text = ""
    @ObservationIgnored var onFinish: (([UInt8]?) -> Void)?
    private var finished = false

    public init(itemName: String, wrongPassword: Bool = false, attempt: Int = 1, userName: String = NSUserName(), detail: String? = nil) {
        self.itemName = itemName; self.wrongPassword = wrongPassword; self.attempt = attempt; self.userName = userName
        self.detail = detail ?? "\(itemName) updates with administrator rights (sudo). Bumpbar passes the password to sudo and does not store it."
    }

    /// OK: the UTF-8 bytes of the field; the field is cleared.
    public func submit() {
        let bytes = Array(text.utf8)
        text = ""
        finish(bytes)
    }

    /// Cancel: nothing is returned (the item becomes Skipped).
    public func cancel() {
        text = ""
        finish(nil)
    }

    private func finish(_ result: [UInt8]?) {
        guard !finished else { return }
        finished = true
        onFinish?(result)
        onFinish = nil
    }
}

public struct PasswordPromptView: View {
    @Bindable var model: PasswordPromptModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.snapshotMode) private var snapshot
    @Environment(\.solidChrome) private var solid
    @FocusState private var focused: Bool

    public init(model: PasswordPromptModel) { self.model = model }

    private var t: Theme { Theme(scheme: scheme) }
    private static let ink = Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)
    private static let soft = Color(red: 74 / 255, green: 74 / 255, blue: 79 / 255)
    private static let gray = Color(red: 110 / 255, green: 110 / 255, blue: 115 / 255)

    public var body: some View {
        VStack(spacing: 0) {
            icon.padding(.bottom, 10)
            Text("\(model.itemName) needs your Mac password to update")
                .font(.ui(13, .bold)).foregroundStyle(Self.ink).multilineTextAlignment(.center)
                .lineSpacing(0).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 16)
                .measured("pw-title", fontSize: 13)
                .padding(.bottom, 6)
            Text(model.detail).font(.ui(11)).foregroundStyle(Self.soft).multilineTextAlignment(.center)
                .lineSpacing(Self.detailSpacing).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .measured("pw-text", fontSize: 11)
                .padding(.bottom, 12)
            field.padding(.bottom, 6)
            if model.wrongPassword {
                Text("Wrong password. Try again.").font(.ui(11)).foregroundStyle(t.red).line(13)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            }
            Text("User: \(model.userName)").font(.ui(11)).foregroundStyle(Self.gray).line(13)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
            HStack(spacing: 8) {
                dialogButton("Cancel", primary: false, key: "pw-cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
                dialogButton("OK", primary: true, key: "pw-ok") { model.submit() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 20).padding(.horizontal, 16).padding(.bottom, 16)
        .frame(width: 300)
        .background(solid ? Color(.sRGB, red: 236 / 255, green: 236 / 255, blue: 236 / 255, opacity: 0.98) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .measured("pw-dialog")
        .onAppear { focused = true }
    }

    static let detailSpacing: CGFloat = max(0, 15.4 - NSLayoutManager().defaultLineHeight(for: NSFont.systemFont(ofSize: 11)))

    private var icon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13)
                .fill(LinearGradient(colors: [Color(red: 0x5a / 255, green: 0xa9 / 255, blue: 1), Color(red: 0x0a / 255, green: 0x63 / 255, blue: 0xd6 / 255)], startPoint: .top, endPoint: .bottom))
            Image(systemName: "arrow.down.circle").font(.system(size: 28, weight: .regular)).foregroundStyle(.white)
            ZStack {
                Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                Image(systemName: "lock.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.ink)
            }
            .frame(width: 24, height: 24)
            .offset(x: 28 + 6 - 12, y: 28 + 6 - 12)
        }
        .frame(width: 56, height: 56)
    }

    private var field: some View {
        Group {
            if snapshot {
                Text(String(repeating: "•", count: max(model.text.count, 8))).font(.ui(13)).foregroundStyle(Self.ink).tracking(2).line(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                SecureField("Password", text: $model.text).textFieldStyle(.plain).font(.ui(13))
                    .foregroundStyle(Self.ink).focused($focused).frame(height: 16)
                    .onSubmit { model.submit() }
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
        .background(RoundedRectangle(cornerRadius: 9).fill(t.accent.opacity(0.45)).padding(-3))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(0.2), lineWidth: 0.5))
        .measured("pw-field", fontSize: 13)
    }

    private func dialogButton(_ title: String, primary: Bool, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.ui(13, .medium)).foregroundStyle(primary ? .white : Self.ink).line(16)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(primary ? t.accent : Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .measured(key, fontSize: 13)
    }
}

// MARK: - Presenter and prompter

/// Shows and closes the dialog. The real one is an `NSPanel`; tests use a fake.
@MainActor
public protocol PromptPresenter: AnyObject {
    func present(_ model: PasswordPromptModel)
    func close()
}

/// Always-on-top panel (modal-panel level, key window, application activated). It does not run a blocking
/// `NSApp.runModal` loop: the main actor keeps serving the app (run events, `dismissPrompt`) while it is open.
@MainActor
public final class PanelPromptPresenter: PromptPresenter {
    private var panel: NSPanel?

    public init() {}

    public func present(_ model: PasswordPromptModel) {
        close()
        let panel = Self.makePanel(for: model)
        panel.center()
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// The configured, not yet shown panel for `model`.
    static func makePanel(for model: PasswordPromptModel) -> NSPanel {
        let host = NSHostingView(rootView: PasswordPromptView(model: model).background(WindowFitter()))
        host.setFrameSize(host.fittingSize)
        let panel = PromptPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.level = .modalPanel
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        return panel
    }

    public func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private final class PromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The real `PasswordPrompter`: one dialog at a time; `dismissPrompt()` closes it and the pending call returns nil.
public final class PasswordPromptController: PasswordPrompter, @unchecked Sendable {
    private let presenterFactory: @MainActor @Sendable () -> any PromptPresenter
    private let userName: String
    private let lock = NSLock()
    private var ticketCounter = 0
    private var dismissedUpTo = 0
    // Main-actor only:
    @MainActor private var presenter: (any PromptPresenter)?
    @MainActor private var current: PasswordPromptModel?

    public init(userName: String = NSUserName(), presenter: @escaping @MainActor @Sendable () -> any PromptPresenter = { PanelPromptPresenter() }) {
        self.userName = userName
        self.presenterFactory = presenter
    }

    public func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        let ticket: Int = lock.withLock { ticketCounter += 1; return ticketCounter }
        return await present(ticket: ticket, item: item, wrong: wrongPassword, attempt: attempt)
    }

    public func dismissPrompt() {
        lock.withLock { dismissedUpTo = ticketCounter }
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                let model = current
                current = nil
                presenter?.close()
                model?.cancel()
            }
        }
    }

    @MainActor private func present(ticket: Int, item: String, wrong: Bool, attempt: Int) async -> [UInt8]? {
        if lock.withLock({ dismissedUpTo >= ticket }) { return nil }
        // A previous dialog that is still open is obsolete.
        current?.cancel()
        let model = PasswordPromptModel(itemName: item, wrongPassword: wrong, attempt: attempt, userName: userName)
        let p = presenter ?? presenterFactory()
        presenter = p
        return await withCheckedContinuation { (cont: CheckedContinuation<[UInt8]?, Never>) in
            model.onFinish = { [weak self] result in
                MainActor.assumeIsolated {
                    if self?.current === model { self?.current = nil; self?.presenter?.close() }
                }
                cont.resume(returning: result)
            }
            current = model
            p.present(model)
        }
    }
}
