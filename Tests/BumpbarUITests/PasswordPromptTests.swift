import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

@MainActor
final class FakePresenter: PromptPresenter {
    private(set) var models: [PasswordPromptModel] = []
    private(set) var closed = 0
    func present(_ model: PasswordPromptModel) { models.append(model) }
    func close() { closed += 1 }
}

@MainActor
struct PasswordPromptTests {
    @Test func submitReturnsUTF8BytesAndClearsTheField() {
        let m = PasswordPromptModel(itemName: "ZeroTier One", userName: "jane")
        var got: [UInt8]??
        m.onFinish = { got = .some($0) }
        m.text = "pässword"
        m.submit()
        #expect(got == .some(Array("pässword".utf8)))
        #expect(m.text == "")
        m.cancel()   // already finished: nothing more is reported
        #expect(got == .some(Array("pässword".utf8)))
    }

    @Test func cancelReturnsNilAndClearsTheField() {
        let m = PasswordPromptModel(itemName: "Magnet")
        var results: [[UInt8]?] = []
        m.onFinish = { results.append($0) }
        m.text = "secret"
        m.cancel()
        #expect(results.count == 1 && results[0] == nil)
        #expect(m.text == "")
    }

    @Test func defaultTextNamesTheItemAndUserComesFromTheSystem() {
        let m = PasswordPromptModel(itemName: "Telegram", wrongPassword: true, attempt: 2)
        #expect(m.detail.hasPrefix("Telegram updates with administrator rights"))
        #expect(m.userName == NSUserName())
        #expect(m.wrongPassword && m.attempt == 2)
    }

    func waitForPresentation(_ p: FakePresenter, count: Int) async {
        for _ in 0..<300 where p.models.count < count { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func controllerReturnsTheTypedBytes() async throws {
        let presenter = FakePresenter()
        let controller = PasswordPromptController(userName: "jane") { presenter }
        let call = Task { await controller.promptForPassword(item: "ZeroTier One", wrongPassword: false, attempt: 1) }
        await waitForPresentation(presenter, count: 1)
        let model = try #require(presenter.models.first)
        #expect(model.itemName == "ZeroTier One" && model.userName == "jane" && !model.wrongPassword)
        model.text = "hunter2"
        model.submit()
        #expect(await call.value == Array("hunter2".utf8))
        #expect(model.text == "")
        #expect(presenter.closed >= 1)
    }

    @Test func controllerPassesWrongPasswordFlagOnRetry() async throws {
        let presenter = FakePresenter()
        let controller = PasswordPromptController { presenter }
        let first = Task { await controller.promptForPassword(item: "A", wrongPassword: false, attempt: 1) }
        await waitForPresentation(presenter, count: 1)
        presenter.models[0].text = "x"; presenter.models[0].submit()
        _ = await first.value
        let second = Task { await controller.promptForPassword(item: "A", wrongPassword: true, attempt: 2) }
        await waitForPresentation(presenter, count: 2)
        #expect(presenter.models[1].wrongPassword && presenter.models[1].attempt == 2)
        presenter.models[1].cancel()
        #expect(await second.value == nil)
    }

    @Test func dismissPromptClosesTheDialogAndReturnsNil() async {
        let presenter = FakePresenter()
        let controller = PasswordPromptController { presenter }
        let call = Task { await controller.promptForPassword(item: "A", wrongPassword: false, attempt: 1) }
        await waitForPresentation(presenter, count: 1)
        presenter.models[0].text = "half-typed"
        controller.dismissPrompt()
        #expect(await call.value == nil)
        #expect(presenter.models[0].text == "")
        #expect(presenter.closed >= 1)
    }

    @Test func dismissWithNoOpenPromptIsHarmlessAndLaterPromptsStillWork() async throws {
        let presenter = FakePresenter()
        let controller = PasswordPromptController { presenter }
        controller.dismissPrompt()
        try? await Task.sleep(for: .milliseconds(30))
        let call = Task { await controller.promptForPassword(item: "A", wrongPassword: false, attempt: 1) }
        await waitForPresentation(presenter, count: 1)
        presenter.models[0].text = "ok"; presenter.models[0].submit()
        #expect(await call.value == Array("ok".utf8))
    }

    @Test func aNewPromptCancelsTheObsoleteOpenOne() async {
        let presenter = FakePresenter()
        let controller = PasswordPromptController { presenter }
        let first = Task { await controller.promptForPassword(item: "A", wrongPassword: false, attempt: 1) }
        await waitForPresentation(presenter, count: 1)
        let second = Task { await controller.promptForPassword(item: "B", wrongPassword: false, attempt: 1) }
        #expect(await first.value == nil)
        await waitForPresentation(presenter, count: 2)
        presenter.models[1].text = "b"; presenter.models[1].submit()
        #expect(await second.value == Array("b".utf8))
    }
}
