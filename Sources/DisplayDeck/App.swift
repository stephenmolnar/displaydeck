import AppKit
import DisplayPrivate
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            DisplayManager.shared.start()
            if Demo.on, Demo.page == "menu" { Demo.showMenu() }
            if !Demo.on, CommandLine.arguments.contains("--diagnose") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { Self.diagnose() }
                return
            }
            MediaKeys.shared.start()
        }
    }

    @MainActor static func diagnose() {
        for d in DisplayManager.shared.displays {
            print("[\(d.id)] \(d.name) main=\(d.isMain) builtin=\(d.isBuiltIn) virtual=\(d.isOurVirtual) mirrorOf=\(d.mirrorOf)")
            print("   uuid=\(d.uuid) vendor=0x\(String(d.vendor, radix: 16)) rotate=\(d.canRotate)")
            print("   ddcAttached=\(d.ddc != nil) ddcWorks=\(d.ddcWorks) brightness=\(d.brightness) contrast=\(String(describing: d.contrast)) volume=\(String(describing: d.volume)) hardware=\(d.usesHardware)")
            print("   current=\(d.current?.resLabel ?? "-") \(d.current?.refreshLabel ?? "") modes=\(d.modes.count) resolutions=\(d.resolutions.count) rates=\(d.refreshRates.map(\.refreshLabel))")
        }
        for s in DPEnumerateExternalAVServices() {
            let c = DDCController(service: s, label: "diag")
            Task {
                let r = await c.read(.brightness)
                print("AV \(s.productName) vendor=0x\(String(s.vendor, radix: 16)) product=\(s.product) serial=\(s.serial) brightness=\(String(describing: r))")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { WindowOpener.openDashboard() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { DisplayManager.shared.shutdown() }
    }
}

@MainActor
enum WindowOpener {
    static var open: OpenWindowAction?
    static func openDashboard() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("dashboard") == true }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            open?(id: "dashboard")
        }
    }
}

struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Image(systemName: "display.2")
            .onAppear { WindowOpener.open = openWindow }
    }
}

@main
struct DisplayDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    init() {
        Secrets.bootstrap()
    }

    var body: some Scene {
        Window("DisplayDeck", id: "dashboard") {
            DashboardView()
        }
        .defaultSize(width: 1000, height: 720)

        MenuBarExtra {
            MenuView()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Window("DisplayDeck Settings", id: "settings") {
            SettingsSection()
                .padding(16)
                .frame(width: 440)
                .fixedSize()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}
