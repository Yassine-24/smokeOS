import AppKit
import SwiftUI
import SmokeOSCore

@main
struct SmokeOSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("smokeOS", id: "ask") {
            AskView(model: model)
        }
        .defaultSize(width: 486, height: 552)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(nsImage: SmokeIcon.menuBar)
                .renderingMode(.original)
        }

        Window("TC002 Simulator", id: "simulator") {
            SimulatorView(model: model)
        }
        .defaultSize(width: 680, height: 610)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(model: model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.applicationIconImage = SmokeIcon.app
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.title == "smokeOS" }?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.title == "smokeOS" }?.makeKeyAndOrderFront(nil)
        return true
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.modeText == "live" ? "Live Slack" : "Demo / offline")
        if model.unreadCount > 0 {
            Text(NotificationCopy.macLabel(count: model.unreadCount))
        }
        Divider()
        Button("Ask Smoke") {
            openWindow(id: "ask")
            NSApp.activate(ignoringOtherApps: true)
        }
        if model.unreadCount > 0 {
            Button("Open notifications") {
                openWindow(id: "ask")
                NSApp.activate(ignoringOtherApps: true)
                Task { await model.openNotifications() }
            }
        }
        if model.canCheckAgain {
            Button("Check again") {
                Task { await model.checkAgain() }
            }
        }
        Divider()
        Button("Simulator…") {
            openWindow(id: "simulator")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink {
            Text("Settings…")
        }
        Divider()
        Button("Quit smokeOS") {
            NSApp.terminate(nil)
        }
    }
}
