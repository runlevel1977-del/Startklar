import Foundation

enum RecoveryFiles {
    static func bootEFIFiles() -> [URL] {
        var files: [URL] = []
        for mount in recoveryMounts() {
            files.append(contentsOf: bootFiles(under: mount))
        }
        var seen = Set<String>()
        return files.filter { seen.insert($0.path).inserted }.sorted { $0.path < $1.path }
    }

    static func mountIfNeeded() throws {
        if !bootEFIFiles().isEmpty { return }
        for device in recoveryDevices() {
            if let point = EFIMounter.mountPoint(of: device), !point.isEmpty { continue }
            do {
                _ = try EFIMounter.mount(device: device)
            } catch EFIError.cancelled {
                throw EFIError.cancelled
            } catch {
                continue
            }
            if !bootEFIFiles().isEmpty { return }
        }
    }

    private static func recoveryMounts() -> [URL] {
        var mounts: [URL] = []
        let known = [
            "/System/Volumes/Recovery",
            "/Volumes/Recovery"
        ]
        for path in known where FileManager.default.fileExists(atPath: path) {
            mounts.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        for device in recoveryDevices() {
            if let point = EFIMounter.mountPoint(of: device), !point.isEmpty {
                mounts.append(URL(fileURLWithPath: point, isDirectory: true))
            }
        }
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey],
            options: []
        ) ?? []
        for url in volumes {
            let name = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
            if name.localizedCaseInsensitiveContains("Recovery") {
                mounts.append(url)
            }
        }
        return mounts
    }

    private static func recoveryDevices() -> [String] {
        guard let list = Shell.plist("/usr/sbin/diskutil", ["list", "-plist"]),
              let disks = list["AllDisksAndPartitions"] as? [[String: Any]] else {
            return []
        }
        var devices: [String] = []
        for disk in disks {
            collectRecovery(disk, into: &devices)
            if let apfs = disk["APFSVolumes"] as? [[String: Any]] {
                for volume in apfs {
                    collectRecovery(volume, into: &devices)
                }
            }
            if let parts = disk["Partitions"] as? [[String: Any]] {
                for part in parts {
                    collectRecovery(part, into: &devices)
                    if let apfs = part["APFSVolumes"] as? [[String: Any]] {
                        for volume in apfs {
                            collectRecovery(volume, into: &devices)
                        }
                    }
                }
            }
        }
        var seen = Set<String>()
        return devices.filter { seen.insert($0).inserted }
    }

    private static func collectRecovery(_ item: [String: Any], into devices: inout [String]) {
        let name = (item["VolumeName"] as? String) ?? (item["Content"] as? String) ?? ""
        let role = (item["Role"] as? String) ?? ""
        let recovery = name.localizedCaseInsensitiveContains("Recovery")
            || role.localizedCaseInsensitiveContains("Recovery")
        guard recovery, let device = item["DeviceIdentifier"] as? String else { return }
        devices.append(device)
    }

    private static func bootFiles(under root: URL) -> [URL] {
        let candidates = [
            root.appendingPathComponent("com.apple.recovery.boot/boot.efi"),
            root.appendingPathComponent("boot.efi"),
            root.appendingPathComponent("System/Library/CoreServices/boot.efi")
        ]
        var found = candidates.filter { FileManager.default.isReadableFile(atPath: $0.path) }
        if found.isEmpty {
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            var depthGuard = 0
            while let item = enumerator?.nextObject() as? URL {
                depthGuard += 1
                if depthGuard > 80 { break }
                if item.lastPathComponent == "boot.efi", FileManager.default.isReadableFile(atPath: item.path) {
                    found.append(item)
                }
            }
        }
        return found
    }
}
