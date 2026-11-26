import SwiftUI
import AppKit
@testable import BumpbarUI

struct SpecRect: Codable { var x, y, w, h: Double }
struct SpecKey: Codable { var rect: SpecRect; var style: [String: JSONValue] }
struct Spec: Codable { var frame: String; var frameRect: SpecFrame; var keys: [String: SpecKey] }
struct SpecFrame: Codable { var w, h: Double }

enum JSONValue: Codable {
    case number(Double), string(String)
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let n = try? c.decode(Double.self) { self = .number(n) } else { self = .string((try? c.decode(String.self)) ?? "") }
    }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); switch self { case .number(let n): try c.encode(n); case .string(let s): try c.encode(s) } }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
}

struct LiveKey: Codable { var x, y, w, h: Double; var fontSize: Double? }
struct LiveRects: Codable { var width: Double; var height: Double; var keys: [String: LiveKey] }

struct DiffRow {
    let key: String, quantity: String
    let mockup: String, live: String
    let delta: String
    let pass: Bool
}

struct FrameResult {
    var rows: [DiffRow]
    var keysPassed: Int { Set(rows.filter(\.pass).map(\.key)).subtracting(failedKeys).count }
    var failedKeys: Set<String> { Set(rows.filter { !$0.pass }.map(\.key)) }
    var totalKeys: Int { Set(rows.map(\.key)).count }
}

enum Fidelity {
    static let tolerance = 2.0

    static var projectRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    static var outputRoot: URL {
        if let p = ProcessInfo.processInfo.environment["BUMPBAR_FIDELITY_OUT"] { return URL(fileURLWithPath: p) }
        return projectRoot.appendingPathComponent(".build/fidelity")
    }

    static func loadSpec(_ frame: String) throws -> Spec {
        let url = projectRoot.appendingPathComponent("docs/mockups/spec/menu-\(frame)/spec.json")
        return try JSONDecoder().decode(Spec.self, from: Data(contentsOf: url))
    }

    /// Renders `view` at scale 2 inside the mockup page backdrop; returns PNG data and the collected rects.
    @MainActor
    static func render<V: View>(_ view: V, width: Double?, dark: Bool = false) throws -> (png: Data, rects: LiveRects) {
        let collector = MeasureCollector()
        let root = view
            .environment(\.solidChrome, true)
            .environment(\.snapshotMode, true)
            .environment(\.colorScheme, dark ? .dark : .light)
            .fixedSize(horizontal: width == nil, vertical: true)
            .measureRoot(collector)
            .background(mockupPageColor)
        let renderer = ImageRenderer(content: root)
        renderer.scale = 2
        if let width { renderer.proposedSize = ProposedViewSize(width: width, height: nil) }
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "fidelity", code: 1, userInfo: [NSLocalizedDescriptionKey: "render failed"])
        }
        var best: [String: MeasureEntry] = [:]
        for e in collector.entries {
            if let cur = best[e.key], (cur.rect.minY, cur.rect.minX) <= (e.rect.minY, e.rect.minX) { continue }
            best[e.key] = e
        }
        let keys = best.mapValues { LiveKey(x: $0.rect.minX, y: $0.rect.minY, w: $0.rect.width, h: $0.rect.height, fontSize: $0.fontSize.map(Double.init)) }
        return (png, LiveRects(width: image.size.width, height: image.size.height, keys: keys))
    }

    static func compare(spec: Spec, live: LiveRects) -> FrameResult {
        var rows: [DiffRow] = []
        func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
        // Whole frame size.
        for (q, m, l) in [("w", spec.frameRect.w, live.width), ("h", spec.frameRect.h, live.height)] {
            rows.append(DiffRow(key: "(frame)", quantity: q, mockup: fmt(m), live: fmt(l), delta: fmt(l - m), pass: abs(l - m) <= tolerance))
        }
        for key in spec.keys.keys.sorted() {
            let s = spec.keys[key]!
            guard let l = live.keys[key] else {
                rows.append(DiffRow(key: key, quantity: "present", mockup: "yes", live: "MISSING", delta: "-", pass: false))
                continue
            }
            for (q, m, v) in [("x", s.rect.x, l.x), ("y", s.rect.y, l.y), ("w", s.rect.w, l.w), ("h", s.rect.h, l.h)] {
                rows.append(DiffRow(key: key, quantity: q, mockup: fmt(m), live: fmt(v), delta: String(format: "%+.1f", v - m), pass: abs(v - m) <= tolerance))
            }
            if let fs = l.fontSize, let mfs = s.style["font-size"]?.number {
                rows.append(DiffRow(key: key, quantity: "font-size", mockup: fmt(mfs), live: fmt(fs), delta: String(format: "%+.2f", fs - mfs), pass: abs(fs - mfs) < 0.01))
            }
        }
        return FrameResult(rows: rows)
    }

    static func diffMarkdown(frame: String, result: FrameResult, known: [String: String]) -> String {
        var md = "# menu-\(frame): mockup vs live\n\nTolerance: \(tolerance) pt on x, y, w, h; font sizes exact.\n\n"
        md += "Keys: \(result.keysPassed) PASS / \(result.failedKeys.count) FAIL of \(result.totalKeys)\n\n"
        md += "| key | quantity | mockup | live | delta | result |\n|---|---|---|---|---|---|\n"
        for r in result.rows {
            md += "| \(r.key) | \(r.quantity) | \(r.mockup) | \(r.live) | \(r.delta) | \(r.pass ? "PASS" : "FAIL") |\n"
        }
        if !known.isEmpty {
            md += "\n## Known divergences\n\n"
            for (k, why) in known.sorted(by: { $0.key < $1.key }) { md += "- \(k): \(why)\n" }
        }
        return md
    }

    /// Writes live.png, live-rects.json, diff.md for one frame; returns the comparison.
    @MainActor
    static func run<V: View>(frame: String, view: V, width: Double?, dark: Bool = false, known: [String: String] = [:]) throws -> FrameResult {
        let spec = try loadSpec(frame)
        let out = outputRoot.appendingPathComponent("menu-\(frame)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let (png, live) = try render(view, width: width, dark: dark)
        try png.write(to: out.appendingPathComponent("live.png"))
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(live).write(to: out.appendingPathComponent("live-rects.json"))
        let result = compare(spec: spec, live: live)
        try diffMarkdown(frame: frame, result: result, known: known).write(to: out.appendingPathComponent("diff.md"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: out.appendingPathComponent("mockup.png"))
        try FileManager.default.copyItem(at: projectRoot.appendingPathComponent("docs/mockups/spec/menu-\(frame)/mockup.png"), to: out.appendingPathComponent("mockup.png"))
        return result
    }
}
