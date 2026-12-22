import AppKit
import ServiceManagement
import SwiftUI

struct MenuView: View {
    @State private var mgr = DisplayManager.shared
    @State private var settings = AppSettings.shared
    @State private var showNewVirtual = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(mgr.displays) { item in
                        DisplayCard(item: item)
                    }
                    if !mgr.disabled.isEmpty {
                        SectionBox(title: "Disabled displays") {
                            ForEach(mgr.disabled.sorted(by: { $0.key < $1.key }), id: \.key) { id, name in
                                HStack {
                                    Text(name).font(.callout)
                                    Spacer()
                                    Button("Enable") { mgr.enable(id) }.controlSize(.small)
                                }
                            }
                        }
                    }
                    VirtualSection(showNew: $showNewVirtual)
                }
                .padding(12)
            }
            .frame(maxHeight: 640)

            if let err = mgr.lastError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err).font(.caption).lineLimit(2)
                    Spacer()
                    Button { mgr.lastError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }

            Divider()
            HStack {
                Button { WindowOpener.openDashboard() } label: { Label("Open DisplayDeck", systemImage: "macwindow") }
                Spacer()
                Button { mgr.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                Spacer()
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "settings")
                } label: { Label("Settings", systemImage: "gearshape") }
                Spacer()
                Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(width: 380)
    }
}

struct SectionBox<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct DisplayCard: View {
    let item: DisplayItem
    @State private var mgr = DisplayManager.shared
    @State private var settings = AppSettings.shared

    private var mirroredBy: [DisplayItem] { mgr.displays.filter { $0.mirrorOf == item.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !item.isOurVirtual { brightnessControls }
            if item.mirrorOf != 0 {
                Text("Mirroring \(mgr.item(for: item.mirrorOf)?.name ?? "display") — resolution follows the source")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                modeControls
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: item.isBuiltIn ? "laptopcomputer" : item.isOurVirtual ? "rectangle.dashed" : "display")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.headline).lineLimit(1)
                HStack(spacing: 4) {
                    if item.isMain { Badge("Main") }
                    if item.isOurVirtual { Badge("Virtual") }
                    if item.mirrorOf != 0 { Badge("Mirror") }
                    if !mirroredBy.isEmpty { Badge("Mirror source") }
                    if item.ddcWorks { Badge("DDC") }
                    if let c = item.current {
                        Text("\(c.pixelWidth)×\(c.pixelHeight)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            actionsMenu
        }
    }

    private var actionsMenu: some View {
        Menu {
            if !item.isMain && item.mirrorOf == 0 {
                Button("Set as Main Display") { mgr.setMain(item) }
            }
            if item.mirrorOf != 0 {
                Button("Stop Mirroring") { mgr.stopMirroring(item) }
            } else {
                Menu("Mirror") {
                    ForEach(mgr.displays.filter { $0.id != item.id && $0.mirrorOf == 0 }) { src in
                        Button("Show \(src.name)") { mgr.mirror(item, onto: src) }
                    }
                }
            }
            if !item.isOurVirtual && !item.isBuiltIn {
                Toggle("Flexible HiDPI (virtual screen)", isOn: Binding(
                    get: { mgr.flexibleHiDPIConfig(for: item)?.enabled == true },
                    set: { mgr.setFlexibleHiDPI(item, on: $0) }))
            }
            if item.canRotate {
                Menu("Rotation") {
                    ForEach([0, 90, 180, 270], id: \.self) { deg in
                        Button {
                            mgr.rotate(item, deg)
                        } label: {
                            if item.rotation == deg { Label("\(deg)°", systemImage: "checkmark") } else { Text("\(deg)°") }
                        }
                    }
                }
            }
            if !item.isOurVirtual {
                Menu("Brightness Control") {
                    ForEach(BrightnessControl.allCases) { c in
                        Button {
                            mgr.setControl(item, c)
                        } label: {
                            if item.control == c { Label(c.label, systemImage: "checkmark") } else { Text(c.label) }
                        }
                    }
                }
            }
            if item.ddc != nil {
                Menu("Input Source") {
                    Section("Standard (MCCS)") {
                        Button("DisplayPort 1") { mgr.setInput(item, 0x0F, lg: false) }
                        Button("DisplayPort 2") { mgr.setInput(item, 0x10, lg: false) }
                        Button("HDMI 1") { mgr.setInput(item, 0x11, lg: false) }
                        Button("HDMI 2") { mgr.setInput(item, 0x12, lg: false) }
                        Button("USB-C") { mgr.setInput(item, 0x1B, lg: false) }
                    }
                    if item.isLG {
                        Section("LG") {
                            Button("DisplayPort") { mgr.setInput(item, 0xD0, lg: true) }
                            Button("USB-C") { mgr.setInput(item, 0xD1, lg: true) }
                            Button("HDMI 1") { mgr.setInput(item, 0x90, lg: true) }
                            Button("HDMI 2") { mgr.setInput(item, 0x91, lg: true) }
                        }
                    }
                }
                Button("Re-detect DDC") { mgr.probeDDC(item) }
                Button("Standby (DDC power off)") { mgr.standby(item) }
            }
            if !item.isOurVirtual && mgr.canDisable(item) {
                Divider()
                Button("Disconnect Display") { mgr.disable(item) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var brightnessControls: some View {
        SliderRow(symbol: "sun.max", value: item.brightness, help: item.usesHardware ? "Hardware brightness" : "Software brightness") {
            mgr.setBrightness(item, $0)
        }
        if settings.showDim {
            SliderRow(symbol: "moon", value: item.dim, range: 0.1...1, help: "Extra software dimming") {
                mgr.setDim(item, $0)
            }
        }
        if let c = item.contrast {
            SliderRow(symbol: "circle.lefthalf.filled", value: c, help: "Contrast") { mgr.setContrast(item, $0) }
        }
        if let v = item.volume {
            SliderRow(symbol: "speaker.wave.2", value: v, help: "Display volume") { mgr.setVolume(item, $0) }
        }
    }

    @ViewBuilder
    private var modeControls: some View {
        HStack(spacing: 8) {
            Menu {
                let res = item.resolutions
                let hidpi = res.filter(\.hiDPI)
                let normal = res.filter { !$0.hiDPI }
                if !hidpi.isEmpty {
                    Section("HiDPI") { ForEach(hidpi) { resButton($0) } }
                }
                Section("Standard") { ForEach(normal) { resButton($0) } }
            } label: {
                Text(item.current?.resLabel ?? "Resolution")
            }
            .frame(maxWidth: .infinity)

            let rates = item.refreshRates
            if rates.count > 1 {
                Menu {
                    ForEach(rates) { m in
                        Button {
                            mgr.setMode(item, m)
                        } label: {
                            if m.refresh == item.current?.refresh { Label(m.refreshLabel, systemImage: "checkmark") } else { Text(m.refreshLabel) }
                        }
                    }
                } label: {
                    Text(item.current?.refreshLabel ?? "Hz")
                }
                .frame(width: 100)
            } else if let c = item.current {
                Text(c.refreshLabel).font(.callout).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
    }

    private func resButton(_ m: ModeOption) -> some View {
        Button {
            mgr.setResolution(item, m)
        } label: {
            if m.resKey == item.current?.resKey { Label(m.resLabel, systemImage: "checkmark") } else { Text(m.resLabel) }
        }
    }
}

struct Badge: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.tint.opacity(0.2), in: Capsule())
    }
}

struct SliderRow: View {
    let symbol: String
    let value: Double
    var range: ClosedRange<Double> = 0...1
    let help: String
    let onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: range)
                .controlSize(.small)
            Text("\(Int((value * 100).rounded()))").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing)
        }
        .help(help)
    }
}

struct VirtualSection: View {
    @Binding var showNew: Bool
    @State private var mgr = DisplayManager.shared
    @State private var name = "Virtual Screen"
    @State private var width = 2560
    @State private var height = 1440
    @State private var hiDPI = true
    @State private var refresh = 60.0

    private let presets: [(String, Int, Int)] = [
        ("1920×1080", 1920, 1080), ("2560×1440", 2560, 1440), ("2560×1080", 2560, 1080),
        ("3440×1440", 3440, 1440), ("3840×2160", 3840, 2160), ("1280×1440", 1280, 1440),
        ("1440×900", 1440, 900), ("2048×1536", 2048, 1536),
    ]

    var body: some View {
        SectionBox(title: "Virtual screens") {
            if mgr.virtualConfigs.isEmpty && !showNew {
                Text("None").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(mgr.virtualConfigs) { cfg in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(cfg.name).font(.callout)
                        Text("\(cfg.width)×\(cfg.height)\(cfg.hiDPI ? " HiDPI" : "") @ \(Int(cfg.refresh)) Hz\(cfg.mirrorTargetUUID != nil ? " · mirrored" : "")")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { cfg.enabled }, set: { _ in mgr.toggleVirtual(cfg) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    Button { mgr.removeVirtual(cfg) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
            }
            if showNew {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    HStack {
                        TextField("W", value: $width, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 70)
                        Text("×")
                        TextField("H", value: $height, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 70)
                        Menu("Presets") {
                            ForEach(presets, id: \.0) { p in Button(p.0) { width = p.1; height = p.2 } }
                        }
                        .fixedSize()
                    }
                    HStack {
                        Toggle("HiDPI", isOn: $hiDPI)
                        Spacer()
                        Picker("", selection: $refresh) {
                            Text("30 Hz").tag(30.0); Text("60 Hz").tag(60.0); Text("120 Hz").tag(120.0)
                        }
                        .labelsHidden().frame(width: 90)
                    }
                    HStack {
                        Button("Cancel") { showNew = false }
                        Spacer()
                        Button("Create") {
                            mgr.addVirtual(VirtualConfig(name: name, width: max(width, 640), height: max(height, 360), hiDPI: hiDPI, refresh: refresh))
                            showNew = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.small)
            } else {
                Button { showNew = true } label: { Label("New Virtual Screen", systemImage: "plus") }
                    .buttonStyle(.borderless).font(.callout)
            }
        }
    }
}

struct SettingsSection: View {
    @State private var settings = AppSettings.shared
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        SectionBox(title: "Settings") {
            Toggle("Launch at login", isOn: Binding(get: { loginEnabled }, set: { on in
                guard !Demo.on else { return }
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    DisplayManager.shared.lastError = "Launch at login: \(error.localizedDescription)"
                }
                loginEnabled = SMAppService.mainApp.status == .enabled
            }))
            Toggle("Brightness keys control displays", isOn: $settings.brightnessKeys)
            Toggle("Keys adjust all displays (not just the one under the cursor)", isOn: $settings.keysControlAll)
            Toggle("Volume keys control display speakers (DDC)", isOn: $settings.volumeKeys)
            Toggle("Show extra dimming slider", isOn: $settings.showDim)
            if !settings.accessibilityTrusted {
                HStack {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("Keyboard control needs Accessibility access").font(.caption)
                    Spacer()
                    Button("Grant") { MediaKeys.shared.requestAccess() }.controlSize(.small)
                }
            }
        }
        .toggleStyle(.checkbox)
        .font(.callout)
    }
}
