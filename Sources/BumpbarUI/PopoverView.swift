import SwiftUI

public struct PopoverView: View {
    public let state: PopoverState
    public let actions: PopoverActions
    /// Real app: about 75% of the screen height, then the list scrolls. Tests: nil (full height).
    public let maxListHeight: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.solidChrome) private var solid
    @Environment(\.snapshotMode) private var snapshot

    public init(state: PopoverState, actions: PopoverActions = .none, maxListHeight: CGFloat? = nil) {
        self.state = state; self.actions = actions; self.maxListHeight = maxListHeight
    }

    private var theme: Theme { Theme(scheme: scheme) }

    public var body: some View {
        VStack(spacing: 0) {
            header
            if let update = state.update { updateBanner(update) }
            versionLine
            if let placeholder = state.filterPlaceholder { filterField(placeholder) }
            listSection
            footer
        }
        .frame(width: 360)
        .background(solid ? theme.popBg : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .focusEffectDisabled()
        .measured("pop")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title).font(.ui(13, .semibold)).foregroundStyle(theme.fg)
                    .line(Metric.lh(13)).frame(maxWidth: .infinity, alignment: .leading)
                    .measured("title", fontSize: 13)
                Text(state.subtitle).font(.ui(11)).foregroundStyle(theme.fg2)
                    .line(Metric.lh(11)).frame(maxWidth: .infinity, alignment: .leading)
                    .measured("subtitle", "sub", fontSize: 11)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            iconButton(busy: state.isBusy, symbol: "arrow.clockwise", help: "Check now", action: actions.checkNow)
                .disabled(state.isBusy)
                .measured("refresh")
            gearMenu.measured("settings")
        }
        .padding(.top, 12).padding(.trailing, 12).padding(.bottom, 10).padding(.leading, 14)
        .measured("hdr")
    }

    /// Gear button: a small menu with Settings and Quit (D-009).
    private var gearMenu: some View {
        Menu {
            Button("Settings…") { actions.openSettings() }
            Divider()
            Button("Quit Bumpbar") { actions.quit() }
        } label: {
            Image(systemName: "gearshape").font(.system(size: 13, weight: .regular)).foregroundStyle(theme.fg2)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Settings")
    }

    private func iconButton(busy: Bool, symbol: String, help: String, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: {
            ZStack {
                if busy { SpinnerArc(size: 15, lineWidth: 1.5) } else { Image(systemName: symbol).font(.system(size: 13, weight: .regular)) }
            }
            .foregroundStyle(theme.fg2)
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: New Bumpbar version

    @ViewBuilder private var versionLine: some View {
        switch state.versionLine {
        case .none: EmptyView()
        case .latest(let v):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.system(size: 11)).foregroundStyle(theme.green)
                    .frame(width: 12, height: 12)
                    .measured("vline-icon")
                Text("Bumpbar \(v) · latest version").font(.ui(11)).foregroundStyle(theme.fg2)
                    .line(Metric.lh(11)).fixedSize()
                    .measured("vline-text", fontSize: 11)
                Spacer(minLength: 0)
            }
            .measured("vline")
            .padding(.leading, 14).padding(.trailing, 12).padding(.bottom, 8)
        case .plain(let v):
            HStack(spacing: 6) {
                Text("Bumpbar \(v)").font(.ui(11)).foregroundStyle(theme.fg2)
                    .line(Metric.lh(11)).fixedSize()
                    .measured("vline-text", fontSize: 11)
                Spacer(minLength: 0)
            }
            .measured("vline")
            .padding(.leading, 14).padding(.trailing, 12).padding(.bottom, 8)
        }
    }

    private func updateBanner(_ u: UpdateBanner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle").font(.system(size: 16, weight: .regular)).foregroundStyle(theme.accent)
                .frame(width: 18, height: 18)
                .measured("self-update-icon")
            VStack(alignment: .leading, spacing: 1) {
                Text("Bumpbar \(u.latest) is available").font(.ui(12, .semibold)).foregroundStyle(theme.fg)
                    .line(Metric.lh(12)).frame(maxWidth: .infinity, alignment: .leading)
                    .measured("self-update-title", fontSize: 12)
                Text("You have \(u.current)").font(.ui(11)).foregroundStyle(theme.fg2)
                    .line(Metric.lh(11)).frame(maxWidth: .infinity, alignment: .leading)
                    .measured("self-update-sub", fontSize: 11)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PillButton(title: "Download") { actions.downloadUpdate() }
                .accessibilityLabel("Download Bumpbar \(u.latest)")
                .measured("self-update-download", fontSize: 12)
            Button { actions.dismissUpdate() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.fg2)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide until the next version")
            .accessibilityLabel("Hide until the next version")
            .measured("self-update-dismiss")
        }
        .padding(.top, 7).padding(.trailing, 6).padding(.bottom, 7).padding(.leading, 10)
        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .measured("self-update")
        .padding(.leading, 14).padding(.trailing, 12).padding(.bottom, 10)
    }

    // MARK: Filter

    private func filterField(_ placeholder: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 9.5, weight: .semibold)).frame(width: 11, height: 11)
            if snapshot {
                Text(state.filterText.isEmpty ? placeholder : state.filterText).font(.ui(12)).line(Metric.lh(12))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(placeholder, text: Binding(get: { state.filterText }, set: { v in actions.setFilter(v) }))
                    .textFieldStyle(.plain).font(.ui(12)).frame(height: Metric.lh(12))
            }
        }
        .foregroundStyle(theme.fg2)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(theme.btnBg, in: RoundedRectangle(cornerRadius: 6))
        .measured("filter", fontSize: 12)
        .padding(.leading, 14).padding(.trailing, 12).padding(.bottom, 8)
    }

    // MARK: List

    @ViewBuilder private var listSection: some View {
        let content = VStack(spacing: 0) {
            Separator(color: theme.sep)
            if state.mode == .empty {
                emptyState
            } else {
                ForEach(Array(state.groups.enumerated()), id: \.element.id) { index, g in
                    GroupView(group: g, isLast: index == state.groups.count - 1, actions: actions, firstCollapsedID: firstID(collapsed: true), firstExpandedID: firstID(collapsed: false))
                }
            }
        }
        .measured("list")
        if let maxListHeight {
            HeightLimitedScroll(maxHeight: maxListHeight) { content }
        } else {
            content
        }
    }

    private func firstID(collapsed: Bool) -> String? {
        state.groups.first { $0.collapsed == collapsed }?.id
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Image(systemName: "checkmark.circle").font(.system(size: 30, weight: .light)).foregroundStyle(theme.green)
                .frame(width: 34, height: 34)
                .frame(height: 37.9, alignment: .top)
            Text("Everything is up to date").font(.ui(13, .semibold)).foregroundStyle(theme.fg)
                .line(Metric.lh(13)).frame(maxWidth: .infinity)
                .measured("empty-title", fontSize: 13)
                .padding(.top, 10)
            Text(state.emptySources).font(.ui(11)).foregroundStyle(theme.fg2)
                .line(Metric.lh(11)).frame(maxWidth: .infinity)
                .measured("empty-sub", fontSize: 11)
                .padding(.top, 3)
        }
        .padding(.top, 36).padding(.horizontal, 20).padding(.bottom, 32)
        .frame(maxWidth: .infinity)
        .measured("empty")
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        if let f = state.footer {
            VStack(spacing: 0) {
                Separator(color: theme.sep)
                HStack(spacing: 8) {
                    switch f {
                    case .updateAll(let count, let note):
                        PrimaryButton(title: "Update all (\(count))", enabled: count > 0) { actions.updateAll() }
                            .measured("update-all", fontSize: 13)
                        if let note {
                            Text(note).font(.ui(11)).foregroundStyle(theme.fg2).line(Metric.lh(11)).fixedSize()
                                .measured("footer-note", fontSize: 11)
                        }
                    case .stop(let requested):
                        PillButton(title: "Stop after current", enabled: !requested) { actions.stop() }
                            .measured("cancel", fontSize: 12)
                    case .done:
                        PrimaryButton(title: "Done") { actions.dismissRun() }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .measured("footer")
        }
    }
}

/// Content at its natural height; once that exceeds `maxHeight` the same content scrolls inside `maxHeight`.
/// Single deterministic pass: a ScrollView's ideal height is its content height, capped by the frame, so the
/// hosting window never sees the full natural height (no measuring state, no greedy first pass).
struct HeightLimitedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView { content }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Group

struct GroupView: View {
    let group: GroupState
    let isLast: Bool
    let actions: PopoverActions
    let firstCollapsedID: String?
    let firstExpandedID: String?
    @Environment(\.colorScheme) private var scheme

    private var theme: Theme { Theme(scheme: scheme) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                groupHeader
                if let major = group.major { majorRow(major) }
                ForEach(group.rows) { RowView(row: $0, actions: actions) }
                if let more = group.more { moreRow(more) }
            }
            .padding(.top, 4)
            .padding(.bottom, group.collapsed == true ? 4 : 6)
            if !isLast { Separator(color: theme.sep) }
        }
        .measured("group")
        .modifier(IfKey(on: group.id == "1", keys: ["group-appstore"]))
        .modifier(IfKey(on: group.id == firstCollapsedID && group.collapsed == true, keys: ["group-collapsed"]))
        .modifier(IfKey(on: group.id == firstExpandedID && group.collapsed == false, keys: ["group-expanded"]))
    }

    private var groupHeader: some View {
        HStack(spacing: 6) {
            if let collapsed = group.collapsed {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.fg2).frame(width: 10, height: 10)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
            }
            Text(group.title).font(.ui(11, .semibold)).foregroundStyle(theme.fg2)
                .line(Metric.lh(11)).fixedSize()
                .measured("group-name", fontSize: 11)
            Text("\(group.count)").font(.ui(10, .semibold)).foregroundStyle(theme.fg2)
                .line(Metric.lh(10)).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(theme.chipBg, in: RoundedRectangle(cornerRadius: 8))
                .measured("group-count", fontSize: 10)
            Spacer(minLength: 0)
            switch group.link {
            case .updateGroup(let label):
                LinkButton(title: label) { actions.updateGroup(group.id) }.measured("group-update", fontSize: 11)
            case .openAppStore:
                LinkButton(title: "Open App Store") { actions.openAppStore() }.measured("open-appstore", fontSize: 11)
            case nil: EmptyView()
            }
        }
        .padding(.top, 8).padding(.trailing, 12).padding(.bottom, 4).padding(.leading, 14)
        .contentShape(Rectangle())
        .onTapGesture { if group.collapsed != nil { actions.toggleGroup(group.id) } }
        .measured("group-hdr")
    }

    private func moreRow(_ m: MoreState) -> some View {
        HStack(spacing: 6) {
            Text("Show \(m.count) more").foregroundStyle(theme.accent).fixedSize()
            Text("· \(m.sample)").foregroundStyle(theme.fg2).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.ui(12))
        .frame(height: Metric.lh(12))
        .padding(.vertical, 6).padding(.trailing, 12).padding(.leading, 14)
        .contentShape(Rectangle())
        .onTapGesture { actions.showMore(group.id) }
        .measured("show-more", fontSize: 12)
    }

    @ViewBuilder private func majorRow(_ m: MajorState) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).frame(width: 10, height: 10)
                .rotationEffect(.degrees(m.expanded ? 90 : 0))
            Text(m.count == 1 ? "1 major update" : "\(m.count) major updates").lineLimit(1).fixedSize()
            Text("· update one at a time").lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.ui(12)).frame(height: Metric.lh(12))
        .foregroundStyle(theme.fg2)
        .padding(.vertical, 6).padding(.trailing, 12).padding(.leading, 14)
        .contentShape(Rectangle())
        .onTapGesture { actions.toggleMajor(group.id) }
        .measured("major-row", fontSize: 12)
        ForEach(m.rows) { RowView(row: $0, actions: actions) }
    }
}

struct IfKey: ViewModifier {
    let on: Bool
    let keys: [String]
    func body(content: Content) -> some View {
        if on { content.modifier(MeasuredModifier(keys: keys, fontSize: nil)) } else { content }
    }
}

// MARK: - Row

struct RowView: View {
    let row: RowState
    let actions: PopoverActions
    @Environment(\.colorScheme) private var scheme

    private var theme: Theme { Theme(scheme: scheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    nameLine
                    versionLine
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.vertical, 5).padding(.trailing, 12).padding(.leading, 14)
            .frame(minHeight: 36)
            .measured("row")
            .modifier(IfKey(on: row.tags.contains(.password), keys: ["row-password"]))
            .modifier(IfKey(on: row.trailing == .copyAndUpdate, keys: ["row-major"]))
            .modifier(IfKey(on: row.id.hasPrefix("macOS:"), keys: ["row-macos"]))
            .modifier(IfKey(on: row.trailing == .status(.skipped, canViewLog: false), keys: ["row-skipped"]))
            if let tail = row.logTail {
                Text(tail).font(.mono(10.5)).foregroundStyle(theme.fg2)
                    .lineSpacing(Self.tailLineSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(theme.chipBg, in: RoundedRectangle(cornerRadius: 6))
                    .measured("log-tail", fontSize: 10.5)
                    .padding(.top, 2).padding(.trailing, 12).padding(.bottom, 8).padding(.leading, 14)
            }
        }
    }

    static let tailLineSpacing: CGFloat = {
        let f = (NSFont(name: "Menlo", size: 10.5) ?? NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular))
        let natural = NSLayoutManager().defaultLineHeight(for: f)
        return max(0, 14.7 - natural)
    }()

    private var nameLine: some View {
        HStack(spacing: 6) {
            // Name wins over the tags (mockup: "macOS Tahoe 26.7.3" stays whole, the tag may overhang).
            Text(row.name).font(.ui(13)).foregroundStyle(theme.fg).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            ForEach(row.tags, id: \.self) { TagView(tag: $0) }
        }
        // minWidth 0: report the column width even when name + tag overhang it (as in the mockup).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: Metric.lh(13))
        .measured("row-name", fontSize: 13)
    }

    private var versionLine: some View {
        var text = Text("")
        if let p = row.sourcePrefix { text = text + Text("\(p) · ") }
        if let from = row.from { text = text + Text("\(from) → ") }
        text = text + Text(row.to).foregroundStyle(theme.fg)
        if let extra = row.extra { text = text + Text(" · \(extra)") }
        return text.font(.ui(11)).monospacedDigit().foregroundStyle(theme.fg2)
            .line(Metric.lh(11)).frame(maxWidth: .infinity, alignment: .leading)
            .measured("row-ver", "row-version", fontSize: 11)
    }

    @ViewBuilder private var trailing: some View {
        switch row.trailing {
        case .update:
            PillButton(title: "Update") { actions.updateItem(row.id) }.measured("row-update", fontSize: 12)
        case .copyAndUpdate:
            Button { actions.copyCommand(row.id) } label: {
                Image(systemName: row.copied ? "checkmark.circle" : "doc.on.doc").font(.system(size: 12, weight: .regular))
                    .foregroundStyle(row.copied ? theme.green : theme.fg2)
                    .frame(width: 24, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.copied ? "Copied" : "Copy command")
            .accessibilityLabel(row.copied ? "Copied" : "Copy command")
            .measured("row-copy")
            .modifier(IfKey(on: row.copied, keys: ["row-copied"]))
            PillButton(title: "Update") { actions.updateItem(row.id) }.measured("row-major-update", fontSize: 12)
        case .openSoftwareUpdate:
            PillButton(title: "Open Software Update", kind: .ghost) { actions.openSoftwareUpdate() }.measured("row-open-su", fontSize: 12)
        case .status(let s, let canLog):
            StatusView(status: s)
            if canLog {
                PillButton(title: "View log", kind: .ghost) { actions.viewLog(row.id) }.measured("row-log", fontSize: 12)
            }
        }
    }
}

struct StatusView: View {
    let status: RowStatus
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Theme(scheme: scheme)
        let (label, color, key): (String, Color, String) = switch status {
        case .done: ("Done", t.green, "status-ok")
        case .updating: ("Updating", t.fg2, "status-running")
        case .queued: ("Queued", t.fg2, "status-queued")
        case .failed: ("Failed", t.red, "status-fail")
        case .skipped: ("Skipped", t.fg2, "status-skipped")
        case .warning: ("Warning", t.orange, "status-warning")
        case .interrupted: ("Interrupted", t.fg2, "status-interrupted")
        }
        HStack(spacing: 5) {
            switch status {
            case .done: Image(systemName: "checkmark.circle").font(.system(size: 11)).frame(width: 12, height: 12)
            case .updating: SpinnerArc(size: 12, lineWidth: 1.6)
            case .failed: Image(systemName: "xmark.circle").font(.system(size: 11)).frame(width: 12, height: 12)
            case .warning: Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).frame(width: 12, height: 12)
            default: EmptyView()
            }
            Text(label).font(.ui(11)).line(Metric.lh(11)).fixedSize()
        }
        .foregroundStyle(color)
        .measured(key, fontSize: 11)
    }
}

struct TagView: View {
    let tag: RowTag
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Theme(scheme: scheme)
        switch tag {
        case .password:
            HStack(spacing: 2) {
                Image(systemName: "lock.fill").font(.system(size: 7.5, weight: .semibold)).frame(width: 9, height: 9)
                Text("password").font(.ui(9.5, .semibold)).line(Metric.lh(9.5)).fixedSize()
            }
            .foregroundStyle(t.fg2)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(t.chipBg, in: RoundedRectangle(cornerRadius: 4))
            .measured("tag-lock", fontSize: 9.5)
        case .major:
            Text("MAJOR").font(.ui(9.5, .bold)).tracking(0.285).line(Metric.lh(9.5)).fixedSize()
                .foregroundStyle(t.orange)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(t.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                .measured("tag-major", fontSize: 9.5)
        case .restart:
            Text("RESTART").font(.ui(9.5, .bold)).tracking(0.285).line(Metric.lh(9.5)).fixedSize()
                .foregroundStyle(t.red)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(t.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}
