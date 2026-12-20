import Darwin
import Foundation

enum WakeError: Error {
    case badMAC
    case notSent
}

enum WakeOnLan {
    static func packet(bytes: [UInt8]) -> [UInt8] {
        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: bytes)
        }
        return packet
    }

    static func send(mac: String) throws {
        guard let macBytes = MACAddress.bytes(from: mac) else { throw WakeError.badMAC }
        let packet = packet(bytes: macBytes)
        var targets = Set(broadcastTargets())
        targets.insert("255.255.255.255")
        var sent = false
        for target in targets where send(packet, to: target, port: 9) {
            sent = true
        }
        if !sent { throw WakeError.notSent }
    }

    private static func broadcastTargets() -> [String] {
        var targets: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = cursor {
            let flags = Int32(interface.pointee.ifa_flags)
            let name = String(cString: interface.pointee.ifa_name)
            if InterfaceNames.isPhysical(name),
               (flags & IFF_UP) != 0,
               (flags & IFF_BROADCAST) != 0,
               let address = interface.pointee.ifa_addr,
               address.pointee.sa_family == sa_family_t(AF_INET),
               let broadcast = interface.pointee.ifa_dstaddr {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(broadcast, socklen_t(broadcast.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    targets.append(String(cString: host))
                }
            }
            cursor = interface.pointee.ifa_next
        }
        return targets
    }

    private static func send(_ packet: [UInt8], to host: String, port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if fd < 0 { return false }
        defer { close(fd) }
        var allow: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &allow, socklen_t(MemoryLayout.size(ofValue: allow)))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &address.sin_addr) != 1 { return false }
        let sent = packet.withUnsafeBytes { buffer -> Int in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    Darwin.sendto(fd, buffer.baseAddress, buffer.count, 0, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent == packet.count
    }
}
