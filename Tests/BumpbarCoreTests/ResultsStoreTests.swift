import Testing
import Foundation
@testable import BumpbarCore

struct ResultsStoreTests {
    func item(_ name: String, source: UpdateSource = .npm) -> UpdateItem {
        UpdateItem(source: source, name: name, currentVersion: "1.0.0", latestVersion: "1.1.0")
    }

    @Test func roundTripKeepsResultsAndCheckTime() {
        let store = ResultsStore(directory: TestPaths.tempDir("results"))
        #expect(store.load() == nil)
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let stored = StoredResults(checkedAt: when, results: [
            SourceResult(target: .npm, items: [item("ms")], issues: [CheckIssue(subject: "x", message: "y")]),
            SourceResult(target: .homebrew, status: .failed("boom")),
            SourceResult(target: .appStore, status: .toolMissing),
        ])
        store.save(stored)
        #expect(store.load() == stored)
    }

    @Test func corruptFileLoadsAsNil() throws {
        let store = ResultsStore(directory: TestPaths.tempDir("results-bad"))
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(store.load() == nil)
    }

    @Test func diffReportsOnlyIdsNotInPrevious() {
        let prev = [SourceResult(target: .npm, items: [item("a"), item("b")])]
        let cur = [SourceResult(target: .npm, items: [item("a"), item("b"), item("c")]),
                   SourceResult(target: .pnpm, items: [item("d", source: .pnpm)])]
        #expect(NewItems.diff(previous: prev, current: cur).map(\.id) == ["npm:c", "pnpm:d"])
    }

    @Test func nothingNewMeansNoMessage() {
        let r = [SourceResult(target: .npm, items: [item("a")])]
        let new = NewItems.diff(previous: r, current: r)
        #expect(new.isEmpty)
        #expect(NewItems.message(for: new) == nil)
    }

    @Test func failedSourceContributesNothingAndNoPreviousCountsAllAsNew() {
        let cur = [SourceResult(target: .npm, items: [item("a")]), SourceResult.failed(.homebrew, "x")]
        #expect(NewItems.diff(previous: nil, current: cur).map(\.id) == ["npm:a"])
        #expect(NewItems.diff(previous: [], current: [SourceResult.failed(.npm, "x")]).isEmpty)
    }

    @Test func messageNamesFirstThreeAndCountsTheRest() {
        let one = NewItems.message(for: [item("ms")])
        #expect(one?.title == "1 new update" && one?.body == "ms")
        let five = NewItems.message(for: ["a", "b", "c", "d", "e"].map { item($0) })
        #expect(five?.title == "5 new updates" && five?.body == "a, b, c and 2 more")
    }
}
