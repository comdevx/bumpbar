import SwiftUI
import AppKit
import BumpbarCore
import BumpbarUI

/// Menu bar agent: no Dock icon. (Bundling with LSUIElement, login item, schedule and notifications: task 5.)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct BumpbarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppFactory.makeModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverRoot(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Bumpbar Settings", id: WindowID.settings) {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)

        Window("Bumpbar Log", id: WindowID.log) {
            LogWindowRoot(model: model)
        }
        .windowResizability(.contentSize)
    }
}
