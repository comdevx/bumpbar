import Foundation
import Testing
@testable import BumpbarCore

/// Real read-only check commands on this Mac through the real parsers.
/// Run with `BUMPBAR_INTEGRATION=1 swift test`. Never installs or upgrades anything.
/// `brew update` is skipped (it changes the local index); softwareupdate is skipped (slow).
@Suite("Integration (real tools)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["BUMPBAR_INTEGRATION"] == "1"))
struct IntegrationTests {
    private let checker = SourceChecker(runner: ProcessRunner(), refreshHomebrewIndex: false)

    private func assertSane(_ r: SourceResult) {
        #expect(r.status == .ok || r.status == .toolMissing, "\(r.target): \(r.status)")
        for item in r.items {
            #expect(NameValidator.isValidPackageName(item.name) || item.source == .macOS)
            #expect(!item.latestVersion.isEmpty)
            #expect(RunPlanner.runnable([item]).isEmpty == (item.notifyOnly != nil))
            if item.notifyOnly == nil {
                #expect((try? UpdateCommandBuilder.command(for: item)) != nil)
            }
        }
    }

    @Test func homebrew() async {
        let r = await checker.check(.homebrew)
        print("integration homebrew: \(r.status) items=\(r.items.count) issues=\(r.issues.map(\.subject))")
        assertSane(r)
        #expect(r.items.allSatisfy { $0.source == .homebrewFormula || $0.source == .homebrewCask })
    }

    @Test func npm() async { let r = await checker.check(.npm); print("integration npm: \(r.status) items=\(r.items.count)"); assertSane(r) }
    @Test func pnpm() async { let r = await checker.check(.pnpm); print("integration pnpm: \(r.status) items=\(r.items.count)"); assertSane(r) }
    @Test func rustup() async { let r = await checker.check(.rustup); print("integration rustup: \(r.status) items=\(r.items.count)"); assertSane(r) }
    @Test func uv() async { let r = await checker.check(.uv); print("integration uv: \(r.status) items=\(r.items.count) issues=\(r.issues.count)"); assertSane(r) }
    @Test func appStore() async { let r = await checker.check(.appStore); print("integration mas: \(r.status) items=\(r.items.count)"); assertSane(r) }
}
