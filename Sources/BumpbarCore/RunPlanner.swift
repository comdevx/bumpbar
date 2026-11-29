import Foundation

public enum RunPlanner {
    /// Stable order: safe (no password) items by group, then password items by group.
    /// Group order: Homebrew, App Store, npm, pnpm, Rust/uv, macOS. Input order is kept inside a group.
    public static func ordered(_ items: [UpdateItem]) -> [UpdateItem] {
        items.enumerated().sorted { a, b in
            if a.element.needsPassword != b.element.needsPassword { return !a.element.needsPassword }
            if a.element.source.group != b.element.source.group { return a.element.source.group < b.element.source.group }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Items an automatic run may touch: notify-only items never.
    public static func runnable(_ items: [UpdateItem]) -> [UpdateItem] {
        items.filter { $0.notifyOnly == nil }
    }

    /// "Update all" (and "Update group"): runnable items in run order.
    public static func updateAll(_ items: [UpdateItem]) -> [UpdateItem] {
        ordered(runnable(items))
    }

    /// What a run may execute (D-013). A single requested major npm/pnpm item runs on its own ("Update" on its row);
    /// in any bulk request majors are dropped as in `updateAll`. macOS items never run.
    public static func plan(_ items: [UpdateItem]) -> [UpdateItem] {
        if items.count == 1, items[0].notifyOnly == .major { return items }
        return updateAll(items)
    }
}
