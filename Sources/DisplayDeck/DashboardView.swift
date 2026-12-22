import AppKit
import ServiceManagement
import SwiftUI

enum DashboardPage: Hashable {
    case overview
    case display(CGDirectDisplayID)
    case virtual
    case activity
    case settings
}

struct AppliedSetting: Identifiable {
    let id = UUID()
    let symbol: String
    let title: String
    let detail: String
    let active: Bool
}

@MainActor
func appliedSettings(_ item: DisplayItem, _ mgr: DisplayManager) -> [AppliedSetting] {
    var out: [AppliedSetting] = []
    let pct = { (v: Double) in "\(Int((v * 100).rounded()))%" }

    if let vcfg = mgr.virtualConfig(for: item) {
        let shownOn = mgr.displays.filter { $0.mirrorOf == item.id }.map(\.name)
        out.append(.init(symbol: "rectangle.dashed", title: "Virtual screen created by DisplayDeck",
                         detail: "\(vcfg.width)×\(vcfg.height)\(vcfg.hiDPI ? " HiDPI" : "") @ \(Int(vcfg.refresh)) Hz" + (shownOn.isEmpty ? "" : " — shown on \(shownOn.joined(separator: ", "))"),
                         active: true))
        return out
    }

    if item.usesHardware {
        out.append(.init(symbol: "sun.max", title: "Brightness \(pct(item.brightness))",
                         detail: item.builtinBrightness ? "Set on the built-in panel's backlight" : "Sent to the monitor over DDC (the monitor's own brightness setting)",
                         active: true))
    } else if item.brightness < 0.999 {
        out.append(.init(symbol: "sun.max", title: "Brightness \(pct(item.brightness))",
                         detail: "Software: the Mac's colour output (gamma) is scaled down. The monitor's own backlight is untouched.",
                         active: true))
    } else {
        out.append(.init(symbol: "sun.max", title: "Brightness 100%",
                         detail: item.ddc != nil && !item.ddcWorks ? "Monitor did not answer DDC, so brightness would be software. Nothing applied at 100%." : "Nothing applied",
                         active: false))
    }

    if item.dim < 0.999 {
        out.append(.init(symbol: "moon", title: "Extra dimming \(pct(item.dim))", detail: "Gamma table scaled on top of brightness", active: true))
    }

    if mgr.gammaActive.contains(item.id) {
        out.append(.init(symbol: "slider.horizontal.3", title: "Gamma table overridden (combined \(pct(item.gammaFactor)))",
                         detail: item.gammaFactor >= 0.999 ? "Back at full output — restored to the colour profile's curve" : "Restored to normal automatically when DisplayDeck quits",
                         active: item.gammaFactor < 0.999))
    }

    if let c = item.contrast {
        out.append(.init(symbol: "circle.lefthalf.filled", title: "Contrast \(pct(c))", detail: "Read from / written to the monitor over DDC", active: false))
    }
    if let v = item.volume {
        out.append(.init(symbol: "speaker.wave.2", title: "Speaker volume \(pct(v))", detail: "Monitor speakers over DDC", active: false))
    }

    if item.mirrorOf != 0 {
        let src = mgr.item(for: item.mirrorOf)
        let viaVirtual = src?.isOurVirtual == true
        out.append(.init(symbol: viaVirtual ? "sparkles.rectangle.stack" : "rectangle.on.rectangle",
                         title: viaVirtual ? "Flexible HiDPI" : "Mirroring \(src?.name ?? "another display")",
                         detail: viaVirtual ? "This monitor shows DisplayDeck's virtual screen \(src?.name ?? ""), rendered at 2× for sharper text" : "macOS display mirroring",
                         active: true))
    }

    if let cur = item.current {
        out.append(.init(symbol: "aspectratio", title: "\(cur.resLabel) @ \(cur.refreshLabel)",
                         detail: cur.hiDPI ? "Looks like \(cur.width)×\(cur.height), rendered at \(cur.pixelWidth)×\(cur.pixelHeight) pixels" : "Native pixels, no scaling",
                         active: false))
    }
    if item.rotation != 0 {
        out.append(.init(symbol: "rotate.right", title: "Rotated \(item.rotation)°", detail: "", active: true))
    }
    if item.isMain {
        out.append(.init(symbol: "menubar.rectangle", title: "Main display", detail: "Has the menu bar and Dock", active: false))
    }
    return out
}

struct DashboardView: View {
    @State private var mgr = DisplayManager.shared
    @State private var page: DashboardPage? = {
        guard Demo.on else { return .overview }
        switch Demo.page {
        case "display": return .display(9001)
        case "virtual": return .virtual
        case "activity": return .activity
        case "settings": return .settings
        default: return .overview
        }
    }()
    @State private var showNewVirtual = Demo.on && Demo.page == "virtual"

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Label("Overview", systemImage: "rectangle.3.group").tag(DashboardPage.overview)
                Section("Displays") {
                    ForEach(mgr.displays) { d in
                        Label {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(d.name)
                                Text(d.current.map { "\($0.resLabel) · \($0.refreshLabel)" } ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: d.isOurVirtual ? "rectangle.dashed" : d.isBuiltIn ? "laptopcomputer" : "display")
                        }
                        .tag(DashboardPage.display(d.id))
                    }
                }
                Section {
                    Label("Virtual Screens", systemImage: "rectangle.dashed").tag(DashboardPage.virtual)
                    Label("Activity", systemImage: "list.bullet.rectangle").tag(DashboardPage.activity)
                    Label("Settings", systemImage: "gearshape").tag(DashboardPage.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            ScrollView {
                Group {
                    switch page ?? .overview {
                    case .overview: OverviewPage(page: $page)
                    case .display(let id):
                        if let item = mgr.item(for: id) { DisplayPage(item: item) } else { Text("Display disconnected").foregroundStyle(.secondary) }
                    case .virtual: VirtualSection(showNew: $showNewVirtual).frame(maxWidth: 520)
                    case .activity: ActivityPage()
                    case .settings: SettingsSection().frame(maxWidth: 520)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .toolbar {
            Button { mgr.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
    }
}

struct OverviewPage: View {
    @Binding var page: DashboardPage?
    @State private var mgr = DisplayManager.shared
    @State private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Connected displays").font(.title2.bold())
            ArrangementView(page: $page)
                .frame(height: 220)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Display"); Text("Looks like"); Text("Refresh"); Text("Brightness"); Text("Method"); Text("Applied by DisplayDeck")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Divider()
                ForEach(mgr.displays) { d in
                    let applied = appliedSettings(d, mgr).filter(\.active)
                    GridRow {
                        Button { page = .display(d.id) } label: {
                            HStack(spacing: 4) {
                                Text(d.name).fontWeight(.medium)
                                if d.isMain { Badge("Main") }
                            }
                        }
                        .buttonStyle(.link)
                        Text(d.current?.resLabel ?? "—")
                        Text(d.current?.refreshLabel ?? "—")
                        Text(d.isOurVirtual ? "—" : "\(Int((d.brightness * d.dim * 100).rounded()))%")
                        Text(d.isOurVirtual ? "Virtual" : d.usesHardware ? (d.builtinBrightness ? "Backlight" : "DDC") : "Software")
                        Text(applied.isEmpty ? "Nothing" : applied.map(\.title).joined(separator: ", "))
                            .foregroundStyle(applied.isEmpty ? .secondary : .primary)
                            .lineLimit(2)
                    }
                }
            }
            .font(.callout)

            Text("What DisplayDeck is doing").font(.headline).padding(.top, 6)
            VStack(alignment: .leading, spacing: 6) {
                StatusLine(on: settings.brightnessKeys && settings.accessibilityTrusted,
                           text: settings.brightnessKeys
                               ? (settings.accessibilityTrusted ? "Intercepting brightness keys → \(settings.keysControlAll ? "all displays" : "display under the cursor")" : "Brightness keys enabled but waiting for Accessibility permission")
                               : "Brightness keys are left to macOS")
                StatusLine(on: settings.volumeKeys, text: settings.volumeKeys ? "Volume keys control monitor speakers over DDC" : "Volume keys are left to macOS")
                StatusLine(on: !mgr.gammaActive.isEmpty && mgr.displays.contains { $0.gammaFactor < 0.999 },
                           text: "Software dimming active on: " + (mgr.displays.filter { $0.gammaFactor < 0.999 && !$0.isOurVirtual }.map(\.name).joined(separator: ", ").nonEmpty ?? "none"))
                StatusLine(on: mgr.virtualConfigs.contains { $0.enabled },
                           text: "Virtual screens: " + (mgr.virtualConfigs.filter(\.enabled).map(\.name).joined(separator: ", ").nonEmpty ?? "none"))
                StatusLine(on: !mgr.disabled.isEmpty, text: "Displays disconnected by DisplayDeck: " + (mgr.disabled.values.sorted().joined(separator: ", ").nonEmpty ?? "none"))
                StatusLine(on: SMAppService.mainApp.status == .enabled, text: SMAppService.mainApp.status == .enabled ? "Launches at login" : "Not set to launch at login")
            }
            .font(.callout)

            HStack {
                Text("Recent activity").font(.headline)
                Spacer()
                Button("Show all") { page = .activity }.buttonStyle(.link)
            }
            .padding(.top, 6)
            ActivityList(entries: Array(mgr.activity.prefix(8)))
        }
    }
}

struct StatusLine: View {
    let on: Bool
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(on ? Color.green : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
            Text(text)
        }
    }
}

struct ArrangementView: View {
    @Binding var page: DashboardPage?
    @State private var mgr = DisplayManager.shared

    var body: some View {
        GeometryReader { geo in
            let shown = mgr.displays.filter { $0.mirrorOf == 0 }
            let union = shown.reduce(CGRect.null) { $0.union($1.bounds) }
            if union.isNull || union.width == 0 {
                Text("No displays").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let pad: CGFloat = 20
                let scale = min((geo.size.width - pad * 2) / union.width, (geo.size.height - pad * 2) / union.height)
                let offX = (geo.size.width - union.width * scale) / 2
                let offY = (geo.size.height - union.height * scale) / 2
                ZStack(alignment: .topLeading) {
                    ForEach(shown) { d in
                        let r = d.bounds
                        let mirrors = mgr.displays.filter { $0.mirrorOf == d.id }
                        Button { page = .display(mirrors.first?.id ?? d.id) } label: {
                            VStack(spacing: 2) {
                                Text(mirrors.isEmpty ? d.name : mirrors.map(\.name).joined(separator: ", ")).font(.callout.weight(.semibold)).lineLimit(1)
                                if !mirrors.isEmpty { Text("via \(d.name)").font(.caption2).foregroundStyle(.secondary) }
                                Text(d.current.map { "\($0.width)×\($0.height)\($0.hiDPI ? " HiDPI" : "")" } ?? "").font(.caption).foregroundStyle(.secondary)
                                if d.isMain { Badge("Main") }
                            }
                            .padding(4)
                            .frame(width: r.width * scale - 4, height: r.height * scale - 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(d.isMain ? 0.35 : 0.2)))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor.opacity(0.7), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .offset(x: offX + (r.minX - union.minX) * scale + 2, y: offY + (r.minY - union.minY) * scale + 2)
                    }
                }
            }
        }
    }
}

struct DisplayPage: View {
    let item: DisplayItem
    @State private var mgr = DisplayManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: item.isOurVirtual ? "rectangle.dashed" : "display").font(.largeTitle)
                VStack(alignment: .leading) {
                    Text(item.name).font(.title2.bold())
                    Text(item.current.map { "\($0.resLabel) · \($0.refreshLabel)" } ?? "").foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Currently applied").font(.headline)
                    ForEach(appliedSettings(item, mgr)) { a in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: a.symbol).frame(width: 20).foregroundStyle(a.active ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.title).fontWeight(a.active ? .semibold : .regular)
                                if !a.detail.isEmpty { Text(a.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Controls").font(.headline)
                    DisplayCard(item: item)
                }
                .frame(width: 380)
            }

            Text("Details").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                detail("Display ID", "\(item.id)")
                detail("UUID", item.uuid)
                detail("Vendor / model / serial", "0x\(String(item.vendor, radix: 16, uppercase: true)) / \(item.model) / \(item.serial)")
                detail("Type", item.isOurVirtual ? "DisplayDeck virtual screen" : item.isBuiltIn ? "Built-in" : "External")
                if let c = item.current {
                    detail("Looks like", "\(c.width) × \(c.height)")
                    detail("Rendered at", "\(c.pixelWidth) × \(c.pixelHeight) pixels")
                }
                detail("Position", "x \(Int(item.bounds.minX)), y \(Int(item.bounds.minY))")
                if item.sizeMM.width > 0 {
                    let inches = (sqrt(item.sizeMM.width * item.sizeMM.width + item.sizeMM.height * item.sizeMM.height) / 25.4)
                    detail("Physical size", String(format: "%.0f × %.0f mm (%.1f″)", item.sizeMM.width, item.sizeMM.height, inches))
                }
                detail("Rotation", "\(item.rotation)°\(item.canRotate ? "" : " (fixed)")")
                detail("Colour profile", item.colorSpace.isEmpty ? "—" : item.colorSpace)
                detail("HDR", item.hdrHeadroom > 1 ? String(format: "Capable (%.1f× headroom)", item.hdrHeadroom) : "No")
                detail("DDC", item.ddc == nil && !item.ddcWorks ? "Not available on this connection" : item.ddcWorks ? "Working" : item.ddcProbed ? "Connected, but the monitor doesn't answer reads" : "Checking…")
                detail("Brightness control", "\(item.control.label) → \(item.usesHardware ? "hardware" : "software")")
                detail("Available modes", "\(item.modes.count) (\(item.resolutions.count) resolutions)")
            }
            .font(.callout)
            .textSelection(.enabled)

            Text("Activity for this display").font(.headline)
            ActivityList(entries: mgr.activity.filter { $0.display == item.name }.prefix(20).map { $0 })
        }
    }

    private func detail(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v)
        }
    }
}

struct ActivityPage: View {
    @State private var mgr = DisplayManager.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Activity").font(.title2.bold())
                Spacer()
                Button("Clear") { mgr.activity.removeAll() }
            }
            ActivityList(entries: mgr.activity)
        }
    }
}

struct ActivityList: View {
    let entries: [LogEntry]
    var body: some View {
        if entries.isEmpty {
            Text("Nothing yet").foregroundStyle(.secondary).font(.callout)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(entries) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(e.date, format: .dateTime.hour().minute().second()).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                        if let d = e.display { Text(d).font(.caption.weight(.semibold)).frame(width: 120, alignment: .leading).lineLimit(1) }
                        else { Text("").frame(width: 120) }
                        Text(e.message).font(.callout).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
