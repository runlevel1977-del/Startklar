import Darwin
import Foundation

enum InterfaceNames {
    static func isPhysical(_ name: String) -> Bool {
        guard name.hasPrefix("en"), name.count > 2 else { return false }
        return name.dropFirst(2).allSatisfy(\.isNumber)
    }
}

enum InterfaceCounters {
    static func read() -> (rx: UInt32, tx: UInt32) {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return (0, 0) }
        defer { freeifaddrs(pointer) }
        var rx: UInt32 = 0
        var tx: UInt32 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = cursor {
            let flags = Int32(interface.pointee.ifa_flags)
            let name = String(cString: interface.pointee.ifa_name)
            if InterfaceNames.isPhysical(name),
               (flags & IFF_UP) != 0,
               (flags & IFF_LOOPBACK) == 0,
               let address = interface.pointee.ifa_addr,
               address.pointee.sa_family == sa_family_t(AF_LINK),
               let dataPointer = interface.pointee.ifa_data {
                let data = dataPointer.assumingMemoryBound(to: if_data.self)
                rx &+= data.pointee.ifi_ibytes
                tx &+= data.pointee.ifi_obytes
            }
            cursor = interface.pointee.ifa_next
        }
        return (rx, tx)
    }
}

final class NetworkMonitor {
    static let shared = NetworkMonitor()
    private var timer: Timer?
    private var last: (rx: UInt32, tx: UInt32, at: Date)?

    func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        let now = Date()
        let counters = InterfaceCounters.read()
        var down = 0.0
        var up = 0.0
        if let last {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0.2, dt < 15 {
                let downBytes = counters.rx &- last.rx
                let upBytes = counters.tx &- last.tx
                let cap: UInt32 = 2_000_000_000
                if downBytes < cap { down = Double(downBytes) / dt }
                if upBytes < cap { up = Double(upBytes) / dt }
            }
        }
        last = (counters.rx, counters.tx, now)
        NetStore.save(NetSample(downBps: down, upBps: up, at: now))
        Reloader.tick()
    }
}

extension Notification.Name {
    static let startklarChanged = Notification.Name("startklarChanged")
}

enum Reloader {
    static func tick() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .startklarChanged, object: nil)
        }
    }

    static func force() {
        tick()
    }
}
