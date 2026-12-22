import Foundation
import DisplayPrivate

enum VCP: UInt8 {
    case brightness = 0x10
    case contrast = 0x12
    case volume = 0x62
    case mute = 0x8D
    case input = 0x60
    case power = 0xD6
}

final class DDCController: @unchecked Sendable {
    private let service: DPAVService
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: [UInt8: UInt16] = [:]
    private var flushing = false

    init(service: DPAVService, label: String) {
        self.service = service
        self.queue = DispatchQueue(label: "ddc.\(label)", qos: .userInitiated)
    }

    private static func checksum(_ seed: UInt8, _ bytes: [UInt8]) -> UInt8 {
        bytes.reduce(seed) { $0 ^ $1 }
    }

    private func writeRaw(_ vcp: UInt8, _ value: UInt16, chip: UInt8 = 0x37, offset: UInt8 = 0x51) -> Bool {
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF)]
        packet.append(Self.checksum(0x6E ^ offset, packet))
        var ok = false
        for _ in 0..<2 {
            ok = service.writeI2CChip(chip, offset: offset, data: Data(packet)) || ok
            usleep(10_000)
        }
        return ok
    }

    private func readRaw(_ vcp: UInt8) -> (current: UInt16, max: UInt16)? {
        var packet: [UInt8] = [0x82, 0x01, vcp]
        packet.append(Self.checksum(0x6E, packet))
        for _ in 0..<4 {
            guard service.writeI2CChip(0x37, offset: 0x51, data: Data(packet)) else {
                usleep(20_000); continue
            }
            usleep(50_000)
            guard let data = service.readI2CChip(0x37, offset: 0x51, length: 12) else {
                usleep(20_000); continue
            }
            let r = [UInt8](data)
            guard r.count >= 10, r[2] == 0x02, r[3] == 0x00, r[4] == vcp else {
                usleep(30_000); continue
            }
            let maxV = UInt16(r[6]) << 8 | UInt16(r[7])
            let cur = UInt16(r[8]) << 8 | UInt16(r[9])
            if maxV == 0 { usleep(30_000); continue }
            return (cur, maxV)
        }
        return nil
    }

    func read(_ vcp: VCP) async -> (current: UInt16, max: UInt16)? {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.readRaw(vcp.rawValue)) }
        }
    }

    func write(_ vcp: VCP, _ value: UInt16) {
        set(vcp.rawValue, value)
    }

    func writeLGInput(_ value: UInt16) {
        queue.async { _ = self.writeRaw(0xF4, value, chip: 0x37, offset: 0x50) }
    }

    private func set(_ vcp: UInt8, _ value: UInt16) {
        lock.lock()
        pending[vcp] = value
        let start = !flushing
        flushing = true
        lock.unlock()
        if start { queue.async { self.flush() } }
    }

    private func flush() {
        while true {
            lock.lock()
            guard let (vcp, value) = pending.first else {
                flushing = false
                lock.unlock()
                return
            }
            pending.removeValue(forKey: vcp)
            lock.unlock()
            _ = writeRaw(vcp, value)
        }
    }
}
