import AppKit
import SwiftUI

/// `--demo [page]` shows invented displays. It never touches real ones: no
/// brightness, gamma, mode or virtual-screen changes, key capture or saved settings.
/// `page` is overview, display, virtual, activity, settings or menu.
enum Demo {
    static let on = CommandLine.arguments.contains("--demo")
    static let page: String = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--demo"), i + 1 < a.count else { return "overview" }
        return a[i + 1]
    }()
    static let defaults: UserDefaults = {
        guard on else { return .standard }
        let d = UserDefaults(suiteName: "displaydeck.demo")!
        d.removePersistentDomain(forName: "displaydeck.demo")
        return d
    }()

    private static func mode(_ w: Int, _ h: Int, _ scale: Int, _ hz: Double) -> ModeOption {
        ModeOption(id: "\(w)x\(h)@\(scale)-\(hz)", width: w, height: h, pixelWidth: w * scale, pixelHeight: h * scale, refresh: hz)
    }

    @MainActor static func fill(_ m: DisplayManager) {
        func add(_ id: UInt32, _ name: String, _ modes: [ModeOption], at origin: CGPoint, mm: CGSize, color: String, _ setup: (DisplayItem) -> Void) {
            let d = DisplayItem(id: id)
            d.uuid = "00000000-DE30-0000-0000-00000000\(id)"
            d.name = name
            d.modes = modes
            d.currentModeID = modes[0].id
            d.bounds = CGRect(origin: origin, size: CGSize(width: modes[0].width, height: modes[0].height))
            d.sizeMM = mm
            d.colorSpace = color
            d.vendor = 0xDE30
            d.model = id
            d.ddcProbed = true
            setup(d)
            m.items[id] = d
            m.displays.append(d)
        }
        add(9001, "UltraWide 34", [mode(3440, 1440, 1, 100), mode(3440, 1440, 1, 60), mode(2560, 1080, 1, 100), mode(1720, 720, 2, 100)],
            at: .zero, mm: CGSize(width: 797, height: 334), color: "Display P3") {
            $0.isMain = true; $0.ddcWorks = true; $0.brightness = 0.72; $0.contrast = 0.7; $0.volume = 0.35; $0.hdrHeadroom = 2; $0.canRotate = true
        }
        add(9002, "Built-in Display", [mode(1512, 982, 2, 120), mode(1512, 982, 2, 60), mode(1800, 1169, 2, 120), mode(1147, 745, 2, 120)],
            at: CGPoint(x: -1512, y: 420), mm: CGSize(width: 302, height: 196), color: "Color LCD") {
            $0.isBuiltIn = true; $0.builtinBrightness = true; $0.brightness = 0.6; $0.hdrHeadroom = 16
        }
        add(9003, "Portrait 27", [mode(1440, 2560, 1, 60), mode(1080, 1920, 1, 60), mode(720, 1280, 2, 60)],
            at: CGPoint(x: 3440, y: -700), mm: CGSize(width: 336, height: 597), color: "sRGB IEC61966-2.1") {
            $0.rotation = 90; $0.canRotate = true; $0.brightness = 0.8; $0.dim = 0.9
        }
        add(9004, "Streaming Canvas", [mode(1920, 1080, 2, 60)], at: CGPoint(x: 760, y: 1440), mm: CGSize(width: 443, height: 249), color: "sRGB IEC61966-2.1") {
            $0.isOurVirtual = true
        }
        m.virtualConfigs = [VirtualConfig(name: "Streaming Canvas", width: 1920, height: 1080, hiDPI: true, refresh: 60),
                            VirtualConfig(name: "Tablet Preview", width: 2048, height: 1536, hiDPI: false, refresh: 60, enabled: false)]
        let log: [(Double, String?, String)] = [
            (40, "UltraWide 34", "Brightness → 72% (DDC hardware)"), (95, "Portrait 27", "Extra dimming → 90%"),
            (130, "Portrait 27", "Brightness → 80% (software gamma)"), (410, "UltraWide 34", "Volume → 35% (DDC)"),
            (640, nil, "Virtual screen Streaming Canvas created (1920×1080 HiDPI)"), (900, "Portrait 27", "Rotation → 90°"),
            (1260, "UltraWide 34", "Resolution → 3440 × 1440 100 Hz"), (1500, "Built-in Display", "Brightness → 60% (built-in)"),
            (1810, "Portrait 27", "DDC not responding — using software brightness"),
            (1811, "UltraWide 34", "DDC detected — brightness 65%, contrast 70%, volume 40%"),
            (1813, "Portrait 27", "Display connected"), (1813, "UltraWide 34", "Display connected"), (1814, nil, "DisplayDeck started"),
        ]
        m.activity = log.map { LogEntry(date: Date().addingTimeInterval(-$0.0), key: "demo", display: $0.1, message: $0.2) }
        AppSettings.shared.accessibilityTrusted = true
    }

    @MainActor private static var menuWindow: NSWindow?
    @MainActor static func showMenu() {
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 380, height: 690), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.contentView = NSHostingView(rootView: MenuView().ignoresSafeArea())
        w.makeKeyAndOrderFront(nil)
        menuWindow = w
    }
}
