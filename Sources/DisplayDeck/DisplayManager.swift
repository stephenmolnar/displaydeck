import AppKit
import CoreGraphics
import DisplayPrivate
import Observation

enum BrightnessControl: String, CaseIterable, Identifiable {
    case auto, hardware, software
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automatic"
        case .hardware: return "Hardware (DDC)"
        case .software: return "Software (gamma)"
        }
    }
}

struct ModeOption: Identifiable, Hashable {
    let id: String
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refresh: Double
    var hiDPI: Bool { pixelWidth > width }
    var resKey: String { "\(width)x\(height)\(hiDPI ? "@2x" : "")" }
    var resLabel: String { "\(width) × \(height)\(hiDPI ? "  HiDPI" : "")" }
    var refreshLabel: String { refresh > 0 ? String(format: refresh.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f Hz" : "%.2f Hz", refresh) : "Default" }
}

struct LogEntry: Identifiable {
    let id = UUID()
    var date: Date
    let key: String
    var display: String?
    var message: String
}

struct VirtualConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var width: Int
    var height: Int
    var hiDPI: Bool
    var refresh: Double
    var serial: UInt32 = UInt32.random(in: 0x1000...0xFFFFFF)
    var enabled: Bool = true
    var mirrorTargetUUID: String?
}

@MainActor
@Observable
final class DisplayItem: Identifiable {
    let id: CGDirectDisplayID
    var uuid: String
    var name: String = ""
    var isBuiltIn = false
    var isMain = false
    var isOurVirtual = false
    var mirrorOf: CGDirectDisplayID = 0
    var modes: [ModeOption] = []
    var currentModeID: String?
    var rotation = 0
    var canRotate = false
    var vendor: UInt32 = 0
    var ddcWorks = false
    var ddcProbed = false
    var builtinBrightness = false
    var control: BrightnessControl = .auto { didSet { save("control", control.rawValue) } }
    var brightness: Double = 1 { didSet { save("brightness", brightness) } }
    var dim: Double = 1 { didSet { save("dim", dim) } }
    var contrast: Double?
    var volume: Double?
    var bounds: CGRect = .zero
    var sizeMM: CGSize = .zero
    var model: UInt32 = 0
    var serial: UInt32 = 0
    var colorSpace: String = ""
    var hdrHeadroom: Double = 1
    var scaleFactor: Double = 1
    var ddcLastWrite: Date?

    @ObservationIgnored var cgModes: [String: CGDisplayMode] = [:]
    @ObservationIgnored var ddc: DDCController?
    @ObservationIgnored var maxBrightness: UInt16 = 100
    @ObservationIgnored var maxContrast: UInt16 = 100
    @ObservationIgnored var maxVolume: UInt16 = 100

    init(id: CGDirectDisplayID) {
        self.id = id
        self.uuid = DisplayItem.uuidString(id)
        let d = Demo.defaults
        if let c = d.string(forKey: key("control")), let v = BrightnessControl(rawValue: c) { control = v }
        if d.object(forKey: key("brightness")) != nil { brightness = d.double(forKey: key("brightness")) }
        if d.object(forKey: key("dim")) != nil { dim = d.double(forKey: key("dim")) }
    }

    static func uuidString(_ id: CGDirectDisplayID) -> String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "id-\(id)" }
        return CFUUIDCreateString(nil, u) as String
    }

    private func key(_ k: String) -> String { "disp.\(uuid).\(k)" }
    private func save(_ k: String, _ v: Any) { Demo.defaults.set(v, forKey: key(k)) }

    var usesHardware: Bool {
        switch control {
        case .software: return false
        case .hardware: return ddc != nil || builtinBrightness
        case .auto: return ddcWorks || builtinBrightness
        }
    }

    var gammaFactor: Double {
        let b = usesHardware ? 1 : max(brightness, 0.05)
        return b * max(dim, 0.1)
    }

    var isLG: Bool { vendor == 0x1E6D || name.uppercased().hasPrefix("LG") }

    var current: ModeOption? { modes.first { $0.id == currentModeID } }

    var resolutions: [ModeOption] {
        var seen = Set<String>()
        return modes
            .sorted { ($0.width, $0.height, $0.hiDPI ? 1 : 0) > ($1.width, $1.height, $1.hiDPI ? 1 : 0) }
            .filter { seen.insert($0.resKey).inserted }
    }

    var refreshRates: [ModeOption] {
        guard let cur = current else { return [] }
        var seen = Set<Double>()
        return modes.filter { $0.resKey == cur.resKey }
            .sorted { $0.refresh > $1.refresh }
            .filter { seen.insert($0.refresh).inserted }
    }
}

@MainActor
@Observable
final class DisplayManager {
    static let shared = DisplayManager()

    var displays: [DisplayItem] = []
    var disabled: [CGDirectDisplayID: String] = [:]
    var virtualConfigs: [VirtualConfig] = [] { didSet { saveVirtualConfigs() } }
    var lastError: String? { didSet { if let lastError { log("error", nil, "Error: \(lastError)") } } }
    var activity: [LogEntry] = []

    @ObservationIgnored var items: [CGDirectDisplayID: DisplayItem] = [:]
    @ObservationIgnored private var liveVirtual: [UUID: DPVirtualDisplay] = [:]
    @ObservationIgnored private var originalGamma: [CGDirectDisplayID: ([CGGammaValue], [CGGammaValue], [CGGammaValue])] = [:]
    @ObservationIgnored private var refreshScheduled = false
    @ObservationIgnored private var lastSignature = ""
    @ObservationIgnored private var avServices: [DPAVService] = []

    private init() {
        if let data = Demo.defaults.data(forKey: "virtualConfigs"),
           let cfgs = try? JSONDecoder().decode([VirtualConfig].self, from: data) {
            virtualConfigs = cfgs
        }
        if let saved = Demo.defaults.dictionary(forKey: "disabledDisplays") as? [String: String] {
            for (k, v) in saved { if let id = UInt32(k) { disabled[id] = v } }
        }
    }

    func log(_ key: String, _ display: DisplayItem?, _ message: String) {
        let now = Date()
        let fullKey = "\(key).\(display?.id ?? 0)"
        if let i = activity.indices.first, activity[i].key == fullKey, now.timeIntervalSince(activity[i].date) < 3 {
            activity[i].message = message
            activity[i].date = now
            return
        }
        activity.insert(LogEntry(date: now, key: fullKey, display: display?.name, message: message), at: 0)
        if activity.count > 500 { activity.removeLast(activity.count - 500) }
    }

    func start() {
        if Demo.on { Demo.fill(self); return }
        log("start", nil, "DisplayDeck started")
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }
            DispatchQueue.main.async { DisplayManager.shared.scheduleRefresh() }
        }, nil)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                DisplayManager.shared.originalGamma.removeAll()
                DisplayManager.shared.scheduleRefresh()
            }
        }
        for cfg in virtualConfigs where cfg.enabled { startVirtual(cfg) }
        refresh()
    }

    func shutdown() {
        guard !Demo.on else { return }
        CGDisplayRestoreColorSyncSettings()
    }

    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.refreshScheduled = false
            self.refresh()
        }
    }

    // MARK: - Enumeration

    func refresh() {
        guard !Demo.on else { return }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        CGGetOnlineDisplayList(32, &ids, &count)
        ids = Array(ids.prefix(Int(count)))

        let ourVirtualIDs = Set(liveVirtual.values.map { $0.displayID })
        var newItems: [CGDirectDisplayID: DisplayItem] = [:]
        var needsDDC: [DisplayItem] = []

        for id in ids {
            let item = items[id] ?? DisplayItem(id: id)
            if items[id] == nil, CGDisplayIsBuiltin(id) == 0 { needsDDC.append(item) }
            newItems[id] = item
            item.isBuiltIn = CGDisplayIsBuiltin(id) != 0
            item.isMain = CGDisplayIsMain(id) != 0
            item.isOurVirtual = ourVirtualIDs.contains(id)
            item.mirrorOf = CGDisplayMirrorsDisplay(id)
            item.vendor = CGDisplayVendorNumber(id)
            item.rotation = Int(CGDisplayRotation(id))
            item.canRotate = !item.isOurVirtual && DPCanChangeOrientation(id)
            item.builtinBrightness = item.isBuiltIn && DPBuiltinBrightnessAvailable(id)
            if item.builtinBrightness {
                let b = DPGetBuiltinBrightness(id)
                if b >= 0 { item.brightness = Double(b) }
            }
            item.name = displayName(id, item: item)
            item.bounds = CGDisplayBounds(id)
            item.sizeMM = CGDisplayScreenSize(id)
            item.model = CGDisplayModelNumber(id)
            item.serial = CGDisplaySerialNumber(id)
            if let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }) {
                item.colorSpace = screen.colorSpace?.localizedName ?? ""
                item.hdrHeadroom = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
                item.scaleFactor = Double(screen.backingScaleFactor)
            }
            loadModes(item)
            disabled.removeValue(forKey: id)
        }
        let added = Set(newItems.keys).subtracting(items.keys)
        let removed = Set(items.keys).subtracting(newItems.keys)
        for id in added { log("connect", newItems[id], "Display connected") }
        for id in removed { log("disconnect", items[id], "Display disconnected") }
        let signature = ids.sorted().map { i -> String in
            let it = newItems[i]!
            return "\(i):\(it.currentModeID ?? ""):\(it.bounds):\(it.mirrorOf):\(it.rotation)"
        }.joined(separator: "|")
        if !lastSignature.isEmpty && signature != lastSignature && added.isEmpty && removed.isEmpty {
            log("reconfig", nil, "Display configuration changed: " + ids.compactMap { newItems[$0] }.map { "\($0.name) \($0.current?.resLabel ?? "") \($0.current?.refreshLabel ?? "")" }.joined(separator: ", "))
        }
        lastSignature = signature
        items = newItems
        displays = ids.compactMap { newItems[$0] }.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            if a.isOurVirtual != b.isOurVirtual { return !a.isOurVirtual }
            return a.name < b.name
        }
        saveDisabled()

        if !needsDDC.isEmpty { attachDDC(needsDDC) }
        reapplyGamma()
    }

    private func displayName(_ id: CGDirectDisplayID, item: DisplayItem) -> String {
        if let cfg = virtualConfigs.first(where: { liveVirtual[$0.id]?.displayID == id }) { return cfg.name }
        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber, n.uint32Value == id {
                return screen.localizedName
            }
        }
        if !item.name.isEmpty { return item.name }
        return item.isBuiltIn ? "Built-in Display" : "Display \(id)"
    }

    private func loadModes(_ item: DisplayItem) {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let list = (CGDisplayCopyAllDisplayModes(item.id, opts) as? [CGDisplayMode]) ?? []
        var modes: [ModeOption] = []
        var map: [String: CGDisplayMode] = [:]
        for m in list where m.isUsableForDesktopGUI() {
            let key = Self.modeKey(m)
            if map[key] != nil { continue }
            map[key] = m
            modes.append(ModeOption(id: key, width: m.width, height: m.height, pixelWidth: m.pixelWidth, pixelHeight: m.pixelHeight, refresh: m.refreshRate))
        }
        item.modes = modes
        item.cgModes = map
        if let cur = CGDisplayCopyDisplayMode(item.id) {
            let key = Self.modeKey(cur)
            if map[key] == nil {
                map[key] = cur
                item.modes.append(ModeOption(id: key, width: cur.width, height: cur.height, pixelWidth: cur.pixelWidth, pixelHeight: cur.pixelHeight, refresh: cur.refreshRate))
                item.cgModes = map
            }
            item.currentModeID = key
        }
    }

    private static func modeKey(_ m: CGDisplayMode) -> String {
        "\(m.width)x\(m.height)p\(m.pixelWidth)x\(m.pixelHeight)@\(Int((m.refreshRate * 100).rounded()))"
    }

    // MARK: - DDC

    private func attachDDC(_ targets: [DisplayItem]) {
        avServices = DPEnumerateExternalAVServices()
        var used = Set<ObjectIdentifier>()
        for item in targets where !item.isOurVirtual {
            let vendor = CGDisplayVendorNumber(item.id)
            let model = CGDisplayModelNumber(item.id)
            let serial = CGDisplaySerialNumber(item.id)
            let candidates = avServices.filter { !used.contains(ObjectIdentifier($0)) }
            let scored = candidates.map { s -> (DPAVService, Int) in
                var score = 0
                if s.vendor == vendor { score += 2 }
                if s.product == model { score += 2 }
                if serial != 0 && s.serial == serial { score += 3 }
                if !s.productName.isEmpty && s.productName == item.name { score += 1 }
                return (s, score)
            }.sorted { $0.1 > $1.1 }
            guard let best = scored.first, best.1 >= 4 || (best.1 >= 2 && targets.count == 1) else { continue }
            used.insert(ObjectIdentifier(best.0))
            item.ddc = DDCController(service: best.0, label: "\(item.id)")
            probeDDC(item)
        }
    }

    func probeDDC(_ item: DisplayItem) {
        guard !Demo.on else { return }
        guard let ddc = item.ddc else { return }
        Task { @MainActor in
            if let b = await ddc.read(.brightness) {
                item.maxBrightness = b.max
                item.ddcWorks = true
                if item.usesHardware { item.brightness = Double(b.current) / Double(b.max) }
            }
            if let c = await ddc.read(.contrast) {
                item.maxContrast = c.max
                item.contrast = Double(c.current) / Double(c.max)
            }
            if let v = await ddc.read(.volume) {
                item.maxVolume = v.max
                item.volume = Double(v.current) / Double(v.max)
            }
            item.ddcProbed = true
            self.log("ddc", item, item.ddcWorks
                ? "DDC detected — brightness \(Int(item.brightness * 100))%, contrast \(item.contrast.map { "\(Int($0 * 100))%" } ?? "n/a"), volume \(item.volume.map { "\(Int($0 * 100))%" } ?? "n/a")"
                : "DDC not responding — using software brightness")
            self.reapplyGamma()
        }
    }

    // MARK: - Brightness

    func setBrightness(_ item: DisplayItem, _ value: Double) {
        item.brightness = min(max(value, 0), 1)
        if item.usesHardware {
            if item.builtinBrightness, !Demo.on {
                _ = DPSetBuiltinBrightness(item.id, Float(item.brightness))
            } else if let ddc = item.ddc {
                ddc.write(.brightness, UInt16((item.brightness * Double(item.maxBrightness)).rounded()))
                item.ddcLastWrite = Date()
            }
        }
        applyGamma(item)
        log("brightness", item, "Brightness → \(Int((item.brightness * 100).rounded()))% (\(item.usesHardware ? (item.builtinBrightness ? "built-in" : "DDC hardware") : "software gamma"))")
    }

    func setDim(_ item: DisplayItem, _ value: Double) {
        item.dim = min(max(value, 0.1), 1)
        applyGamma(item)
        log("dim", item, "Extra dimming → \(Int((item.dim * 100).rounded()))%")
    }

    func setContrast(_ item: DisplayItem, _ value: Double) {
        item.contrast = value
        item.ddc?.write(.contrast, UInt16((value * Double(item.maxContrast)).rounded()))
        log("contrast", item, "Contrast → \(Int((value * 100).rounded()))% (DDC)")
    }

    func setVolume(_ item: DisplayItem, _ value: Double) {
        item.volume = min(max(value, 0), 1)
        item.ddc?.write(.volume, UInt16((item.volume! * Double(item.maxVolume)).rounded()))
        log("volume", item, "Volume → \(Int((item.volume! * 100).rounded()))% (DDC)")
    }

    func setControl(_ item: DisplayItem, _ c: BrightnessControl) {
        item.control = c
        log("control", item, "Brightness control set to \(c.label)")
        if item.usesHardware { setBrightness(item, item.brightness) }
        applyGamma(item)
    }

    func setInput(_ item: DisplayItem, _ value: UInt16, lg: Bool) {
        if lg { item.ddc?.writeLGInput(value) } else { item.ddc?.write(.input, value) }
        log("input", item, "Input source → 0x\(String(value, radix: 16, uppercase: true))\(lg ? " (LG)" : "")")
    }

    func standby(_ item: DisplayItem) {
        item.ddc?.write(.power, 4)
        log("standby", item, "Sent DDC standby")
    }

    private func applyGamma(_ item: DisplayItem) {
        guard !Demo.on else { return }
        let f = item.gammaFactor
        if f >= 0.999 && originalGamma[item.id] == nil { return }
        if originalGamma[item.id] == nil {
            var r = [CGGammaValue](repeating: 0, count: 256), g = r, b = r
            var n: UInt32 = 0
            guard CGGetDisplayTransferByTable(item.id, 256, &r, &g, &b, &n) == .success, n > 0 else { return }
            originalGamma[item.id] = (Array(r.prefix(Int(n))), Array(g.prefix(Int(n))), Array(b.prefix(Int(n))))
        }
        guard let (r, g, b) = originalGamma[item.id] else { return }
        let ff = CGGammaValue(f)
        CGSetDisplayTransferByTable(item.id, UInt32(r.count), r.map { $0 * ff }, g.map { $0 * ff }, b.map { $0 * ff })
    }

    func reapplyGamma() {
        for item in items.values where !item.isOurVirtual { applyGamma(item) }
    }

    // MARK: - Modes / arrangement

    private func configure(_ body: (CGDisplayConfigRef) -> Void) {
        guard !Demo.on else { return }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        body(cfg)
        let err = CGCompleteDisplayConfiguration(cfg, .permanently)
        if err != .success { lastError = "Display configuration failed (\(err.rawValue))" }
        scheduleRefresh()
    }

    func setResolution(_ item: DisplayItem, _ option: ModeOption) {
        let preferred = item.current?.refresh ?? option.refresh
        let match = item.modes.filter { $0.resKey == option.resKey }
            .min { abs($0.refresh - preferred) < abs($1.refresh - preferred) } ?? option
        setMode(item, match)
    }

    func setMode(_ item: DisplayItem, _ option: ModeOption) {
        guard let mode = item.cgModes[option.id] else { return }
        log("mode", item, "Resolution → \(option.resLabel) \(option.refreshLabel)")
        configure { CGConfigureDisplayWithDisplayMode($0, item.id, mode, nil) }
    }

    func setMain(_ item: DisplayItem) {
        let origin = CGDisplayBounds(item.id).origin
        log("main", item, "Set as main display")
        configure { cfg in
            for d in displays where d.mirrorOf == 0 {
                let o = CGDisplayBounds(d.id).origin
                CGConfigureDisplayOrigin(cfg, d.id, Int32(o.x - origin.x), Int32(o.y - origin.y))
            }
        }
    }

    func mirror(_ item: DisplayItem, onto source: DisplayItem) {
        log("mirror", item, "Mirroring \(source.name)")
        configure { CGConfigureDisplayMirrorOfDisplay($0, item.id, source.id) }
    }

    func stopMirroring(_ item: DisplayItem) {
        log("mirror", item, "Stopped mirroring")
        configure { CGConfigureDisplayMirrorOfDisplay($0, item.id, kCGNullDirectDisplay) }
    }

    func rotate(_ item: DisplayItem, _ degrees: Int) {
        guard !Demo.on else { return }
        log("rotate", item, "Rotation → \(degrees)°")
        if !DPSetOrientation(item.id, Int32(degrees)) { lastError = "Rotation not supported for \(item.name)" }
        scheduleRefresh()
    }

    func canDisable(_ item: DisplayItem) -> Bool {
        DPDisplayEnableAvailable() && displays.filter { $0.mirrorOf == 0 && $0.id != item.id }.count >= 1
    }

    func disable(_ item: DisplayItem) {
        guard canDisable(item) else { return }
        disabled[item.id] = item.name
        log("disable", item, "Display disconnected by DisplayDeck")
        saveDisabled()
        configure { _ = DPConfigureDisplayEnabled($0, item.id, false) }
    }

    func enable(_ id: CGDirectDisplayID) {
        log("enable", nil, "Re-enabled \(disabled[id] ?? "display \(id)")")
        configure { _ = DPConfigureDisplayEnabled($0, id, true) }
        disabled.removeValue(forKey: id)
        saveDisabled()
    }

    private func saveDisabled() {
        Demo.defaults.set(Dictionary(uniqueKeysWithValues: disabled.map { (String($0.key), $0.value) }), forKey: "disabledDisplays")
    }

    // MARK: - Virtual screens

    private func saveVirtualConfigs() {
        if let data = try? JSONEncoder().encode(virtualConfigs) {
            Demo.defaults.set(data, forKey: "virtualConfigs")
        }
    }

    func isLive(_ cfg: VirtualConfig) -> Bool { liveVirtual[cfg.id] != nil }

    func virtualDisplayID(_ cfg: VirtualConfig) -> CGDirectDisplayID? { liveVirtual[cfg.id]?.displayID }

    func virtualConfig(for item: DisplayItem) -> VirtualConfig? {
        if Demo.on { return virtualConfigs.first { $0.name == item.name } }
        return virtualConfigs.first { liveVirtual[$0.id]?.displayID == item.id }
    }

    var gammaActive: [CGDirectDisplayID] {
        Demo.on ? displays.filter { $0.gammaFactor < 0.999 }.map(\.id) : Array(originalGamma.keys)
    }

    func addVirtual(_ cfg: VirtualConfig) {
        virtualConfigs.append(cfg)
        startVirtual(cfg)
    }

    func toggleVirtual(_ cfg: VirtualConfig) {
        guard let i = virtualConfigs.firstIndex(where: { $0.id == cfg.id }) else { return }
        virtualConfigs[i].enabled.toggle()
        if virtualConfigs[i].enabled { startVirtual(virtualConfigs[i]) } else { stopVirtual(cfg.id) }
    }

    func removeVirtual(_ cfg: VirtualConfig) {
        stopVirtual(cfg.id)
        virtualConfigs.removeAll { $0.id == cfg.id }
    }

    private func startVirtual(_ cfg: VirtualConfig) {
        guard !Demo.on else { return }
        guard liveVirtual[cfg.id] == nil else { return }
        guard DPVirtualDisplaysAvailable() else { lastError = "Virtual displays are not available on this macOS"; return }
        let scale = cfg.hiDPI ? 2 : 1
        let mmPerPoint = 25.4 / 110.0
        guard let vd = DPVirtualDisplay(name: cfg.name,
                                        pixelWidth: UInt(cfg.width * scale),
                                        pixelHeight: UInt(cfg.height * scale),
                                        hiDPI: cfg.hiDPI,
                                        refreshRate: cfg.refresh,
                                        serial: cfg.serial,
                                        widthMillimeters: Double(cfg.width) * mmPerPoint,
                                        heightMillimeters: Double(cfg.height) * mmPerPoint) else {
            lastError = "Could not create virtual screen \(cfg.name)"
            return
        }
        liveVirtual[cfg.id] = vd
        log("virtual", nil, "Virtual screen \(cfg.name) created (\(cfg.width)×\(cfg.height)\(cfg.hiDPI ? " HiDPI" : ""))")
        let vid = vd.displayID
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.refresh()
            guard let item = self.items[vid] else { return }
            if let best = item.modes.first(where: { $0.width == cfg.width && $0.height == cfg.height && $0.hiDPI == cfg.hiDPI }),
               best.id != item.currentModeID {
                self.setMode(item, best)
            }
            if let target = cfg.mirrorTargetUUID, let phys = self.items.values.first(where: { $0.uuid == target }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    self.log("mirror", phys, "Now showing virtual screen \(cfg.name) (Flexible HiDPI)")
                    self.configure { CGConfigureDisplayMirrorOfDisplay($0, phys.id, vid) }
                }
            }
        }
    }

    private func stopVirtual(_ id: UUID) {
        guard let vd = liveVirtual[id] else { return }
        log("virtual", nil, "Virtual screen \(virtualConfigs.first { $0.id == id }?.name ?? "") removed")
        let vid = vd.displayID
        let mirrors = displays.filter { $0.mirrorOf == vid }
        if !mirrors.isEmpty {
            configure { cfg in for m in mirrors { CGConfigureDisplayMirrorOfDisplay(cfg, m.id, kCGNullDirectDisplay) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (mirrors.isEmpty ? 0 : 0.8)) {
            self.liveVirtual.removeValue(forKey: id)
            self.scheduleRefresh()
        }
    }

    func flexibleHiDPIConfig(for item: DisplayItem) -> VirtualConfig? {
        virtualConfigs.first { $0.mirrorTargetUUID == item.uuid }
    }

    func setFlexibleHiDPI(_ item: DisplayItem, on: Bool) {
        if on {
            if let existing = flexibleHiDPIConfig(for: item) {
                if !existing.enabled { toggleVirtual(existing) }
                return
            }
            let native = item.modes.filter { !$0.hiDPI }.max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
            let w = native?.pixelWidth ?? item.current?.pixelWidth ?? 1920
            let h = native?.pixelHeight ?? item.current?.pixelHeight ?? 1080
            let rate = item.current?.refresh ?? 60
            addVirtual(VirtualConfig(name: "\(item.name) HiDPI", width: w, height: h, hiDPI: true, refresh: rate > 0 ? rate : 60, mirrorTargetUUID: item.uuid))
        } else if let existing = flexibleHiDPIConfig(for: item) {
            removeVirtual(existing)
        }
    }

    // MARK: - Lookup

    func item(for id: CGDirectDisplayID) -> DisplayItem? { items[id] }

    func displayUnderMouse() -> DisplayItem? {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }),
              let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let item = items[n.uint32Value] else { return displays.first }
        if item.isOurVirtual, let phys = displays.first(where: { $0.mirrorOf == item.id }) { return phys }
        return item
    }
}
