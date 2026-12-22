import AppKit
import ApplicationServices
import SwiftUI

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()
    var brightnessKeys: Bool = Demo.defaults.object(forKey: "brightnessKeys") as? Bool ?? true {
        didSet { Demo.defaults.set(brightnessKeys, forKey: "brightnessKeys") }
    }
    var keysControlAll: Bool = Demo.defaults.bool(forKey: "keysControlAll") {
        didSet { Demo.defaults.set(keysControlAll, forKey: "keysControlAll") }
    }
    var volumeKeys: Bool = Demo.defaults.bool(forKey: "volumeKeys") {
        didSet { Demo.defaults.set(volumeKeys, forKey: "volumeKeys") }
    }
    var showDim: Bool = Demo.defaults.object(forKey: "showDim") as? Bool ?? true {
        didSet { Demo.defaults.set(showDim, forKey: "showDim") }
    }
    var accessibilityTrusted = AXIsProcessTrusted()
}

@MainActor
final class MediaKeys {
    static let shared = MediaKeys()
    private var tap: CFMachPort?
    private var timer: Timer?

    func start() {
        guard !Demo.on else { return }
        if AXIsProcessTrusted() {
            install()
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if AXIsProcessTrusted() {
                        AppSettings.shared.accessibilityTrusted = true
                        MediaKeys.shared.timer?.invalidate()
                        MediaKeys.shared.install()
                    }
                }
            }
        }
    }

    func requestAccess() {
        guard !Demo.on else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func install() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << 14)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { MediaKeys.shared.reenable() }
                return Unmanaged.passUnretained(event)
            }
            guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            let code = Int((ns.data1 & 0xFFFF0000) >> 16)
            let flags = ns.data1 & 0xFFFF
            let down = ((flags & 0xFF00) >> 8) == 0xA
            let repeated = (flags & 0x1) == 1
            let mods = ns.modifierFlags
            let handled = MainActor.assumeIsolated {
                MediaKeys.shared.handle(code: code, down: down, repeated: repeated, mods: mods)
            }
            return handled ? nil : Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback, userInfo: nil) else { return }
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func handle(code: Int, down: Bool, repeated: Bool, mods: NSEvent.ModifierFlags) -> Bool {
        let settings = AppSettings.shared
        let mgr = DisplayManager.shared
        let fine = mods.contains(.shift) && mods.contains(.option)
        let step = fine ? 1.0 / 64.0 : 1.0 / 16.0

        switch code {
        case 2, 3:
            guard settings.brightnessKeys else { return false }
            guard down else { return true }
            let targets: [DisplayItem] = settings.keysControlAll
                ? mgr.displays.filter { !$0.isOurVirtual }
                : [mgr.displayUnderMouse()].compactMap { $0 }
            guard !targets.isEmpty else { return false }
            let delta = code == 2 ? step : -step
            for t in targets {
                if t.brightness <= 0.001 && delta < 0 && t.dim > 0.1 {
                    mgr.setDim(t, t.dim + delta)
                } else if delta > 0 && t.dim < 1 {
                    mgr.setDim(t, t.dim + delta)
                } else {
                    mgr.setBrightness(t, (t.brightness + delta).quantized(step))
                }
            }
            if let first = targets.first { HUD.shared.show(symbol: "sun.max.fill", value: first.brightness, on: first.id) }
            return true
        case 0, 1, 7:
            guard settings.volumeKeys, let t = mgr.displayUnderMouse(), let vol = t.volume else { return false }
            guard down else { return true }
            if code == 7 {
                t.ddc?.write(.mute, 1)
                HUD.shared.show(symbol: "speaker.slash.fill", value: 0, on: t.id)
            } else {
                let v = (vol + (code == 0 ? step : -step)).quantized(step)
                mgr.setVolume(t, v)
                HUD.shared.show(symbol: v > 0 ? "speaker.wave.2.fill" : "speaker.fill", value: t.volume ?? v, on: t.id)
            }
            return true
        default:
            return false
        }
    }
}

private extension Double {
    func quantized(_ step: Double) -> Double {
        min(max((self / step).rounded() * step, 0), 1)
    }
}

@MainActor
final class HUD {
    static let shared = HUD()
    private var panel: NSPanel?
    private var model = HUDModel()
    private var hideWork: DispatchWorkItem?

    func show(symbol: String, value: Double, on display: CGDirectDisplayID) {
        model.symbol = symbol
        model.value = value
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        } ?? NSScreen.main
        if let f = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: f.midX - 100, y: f.minY + 120))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                self?.panel?.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        p.hasShadow = false
        p.contentView = NSHostingView(rootView: HUDView(model: model))
        return p
    }
}

@Observable
final class HUDModel {
    var symbol = "sun.max.fill"
    var value = 0.5
}

struct HUDView: View {
    var model: HUDModel
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: model.symbol)
                .font(.system(size: 64, weight: .regular))
                .foregroundStyle(.primary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.2))
                    Capsule().fill(.primary).frame(width: geo.size.width * model.value)
                }
            }
            .frame(height: 6)
            .padding(.horizontal, 24)
        }
        .frame(width: 200, height: 200)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }
}
