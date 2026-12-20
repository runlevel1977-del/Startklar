import Foundation
import os

private let efiLog = Logger(subsystem: "app.startklar", category: "efi")

enum EFIError: Error {
    case invalidDevice
    case cancelled
    case failed(String)
}

enum EFIMounter {
    struct Partition {
        var device: String
        var wholeDisk: String
        var mountPoint: String?
    }

    private static let efiGUIDSuffix = "-F81F-11D2-BA4B-00A0C93EC93B"

    /// EFI der Platte, auf der das gestartete System liegt. Andere EFI-Partitionen bleiben unberührt.
    static func findBootPartition() -> Partition? {
        guard let info = Shell.plist("/usr/sbin/diskutil", ["info", "-plist", "/"]),
              let list = Shell.plist("/usr/sbin/diskutil", ["list", "-plist"]) else {
            return nil
        }
        let disks = bootWholeDisks(from: info)
        for disk in disks {
            if let partition = efiPartition(on: disk, list: list) {
                return partition
            }
        }
        return nil
    }

    static func mount(device: String) throws -> String {
        guard device.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil else {
            throw EFIError.invalidDevice
        }
        if let point = mountPoint(of: device), !point.isEmpty {
            return point
        }
        let script = """
        do shell script "if /usr/sbin/diskutil mount \(device); then exit 0; fi; /bin/mkdir -p /Volumes/EFI && /sbin/mount -t msdos /dev/\(device) /Volumes/EFI" with administrator privileges
        """
        let result = Shell.run("/usr/bin/osascript", ["-e", script])
        if let point = mountPoint(of: device), !point.isEmpty {
            return point
        }
        if result.status != 0 {
            let message = result.text
            efiLog.error("mount \(device, privacy: .public): \(message, privacy: .public)")
            if isCancelled(message) {
                throw EFIError.cancelled
            }
            throw EFIError.failed(message)
        }
        return "/Volumes/EFI"
    }

    static func unmount(device: String) throws {
        guard device.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil else {
            throw EFIError.invalidDevice
        }
        let script: String
        if let point = mountPoint(of: device), !point.isEmpty {
            let applePoint = point
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            script = "do shell script \"if /sbin/umount \" & quoted form of \"\(applePoint)\" & \"; then exit 0; fi; /usr/sbin/diskutil unmount \(device)\" with administrator privileges"
        } else {
            script = "do shell script \"/usr/sbin/diskutil unmount \(device)\" with administrator privileges"
        }
        let result = Shell.run("/usr/bin/osascript", ["-e", script])
        if result.status != 0 {
            let message = result.text
            efiLog.error("unmount \(device, privacy: .public): \(message, privacy: .public)")
            if isCancelled(message) {
                throw EFIError.cancelled
            }
            throw EFIError.failed(message)
        }
    }

    static func isCancelled(_ message: String) -> Bool {
        message.contains("-128")
            || message.localizedCaseInsensitiveContains("cancel")
            || message.localizedCaseInsensitiveContains("abgebrochen")
    }

    private static func bootWholeDisks(from info: [String: Any]) -> [String] {
        var disks: [String] = []
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]] {
            for store in stores {
                if let identifier = store["APFSPhysicalStore"] as? String {
                    disks.append(wholeDisk(of: identifier))
                }
            }
        }
        if disks.isEmpty, let parent = info["ParentWholeDisk"] as? String {
            disks.append(wholeDisk(of: parent))
        }
        var seen = Set<String>()
        return disks.filter { seen.insert($0).inserted }
    }

    private static func wholeDisk(of identifier: String) -> String {
        guard let match = identifier.range(of: #"^disk[0-9]+"#, options: .regularExpression) else {
            return identifier
        }
        return String(identifier[match])
    }

    private static func efiPartition(on wholeDisk: String, list: [String: Any]) -> Partition? {
        guard let all = list["AllDisksAndPartitions"] as? [[String: Any]],
              let disk = all.first(where: { ($0["DeviceIdentifier"] as? String) == wholeDisk }),
              let parts = disk["Partitions"] as? [[String: Any]] else {
            return nil
        }
        for part in parts where isEFI(part) {
            guard let device = part["DeviceIdentifier"] as? String else { continue }
            let listed = part["MountPoint"] as? String
            let mounted = (listed?.isEmpty == false) ? listed : mountPoint(of: device)
            return Partition(device: device, wholeDisk: wholeDisk, mountPoint: mounted)
        }
        return nil
    }

    private static func isEFI(_ part: [String: Any]) -> Bool {
        let content = (part["Content"] as? String) ?? ""
        if content.caseInsensitiveCompare("EFI") == .orderedSame { return true }
        return content.uppercased().hasSuffix(efiGUIDSuffix)
    }

    static func mountPoint(of device: String) -> String? {
        if let info = Shell.plist("/usr/sbin/diskutil", ["info", "-plist", device]) {
            let mount = info["MountPoint"] as? String
            if let mount, !mount.isEmpty { return mount }
        }
        let listed = Shell.run("/sbin/mount", [])
        let prefix = "/dev/\(device) on "
        for line in listed.text.split(separator: "\n") {
            guard line.hasPrefix(prefix) else { continue }
            let rest = line.dropFirst(prefix.count)
            guard let end = rest.range(of: " (") else { continue }
            let path = String(rest[..<end.lowerBound])
            if !path.isEmpty { return path }
        }
        return nil
    }
}
