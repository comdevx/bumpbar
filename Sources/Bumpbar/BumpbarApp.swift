import SwiftUI
import AppKit
import ServiceManagement
import BumpbarCore
import BumpbarUI

/// Menu bar agent: no Dock icon (LSUIElement in the bundle, accessory policy as a fallback).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var termSource: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // SIGTERM (a clean quit from scripts) goes through the normal terminate path so the password is wiped.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termSource = source
        MainActor.assumeIsolated { AppServices.shared.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppServices.shared.broker.wipe() }
    }
}

struct BumpbarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppServices.shared.model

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

@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        // Hidden QA helper: report or change the login item of THIS bundle, then exit (never opens the app).
        if let i = args.firstIndex(of: "--qa-login-item") {
            qaLoginItem(args.dropFirst(i + 1).first ?? "status")
            exit(0)
        }
        // Single instance: decided before any state is touched (a second process must not recover the first one's run).
        let running = MainActor.assumeIsolated { SingleInstance.runningApps() }
        if case .activateOtherAndExit(let pid) = SingleInstance.decide(running: running, ownPID: ProcessInfo.processInfo.processIdentifier) {
            NSRunningApplication(processIdentifier: pid)?.activate()
            exit(0)
        }
        BumpbarApp.main()
    }

    private static func qaLoginItem(_ action: String) {
        let service = SMAppService.mainApp
        do {
            switch action {
            case "register": try service.register()
            case "unregister": try service.unregister()
            default: break
            }
        } catch { print("error: \(error)") }
        print("login item status: \(service.status.rawValue) (0 notRegistered, 1 enabled, 2 requiresApproval, 3 notFound)")
    }
}
