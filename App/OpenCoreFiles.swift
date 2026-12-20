import Foundation

enum OpenCoreFiles {
    struct Item {
        var source: URL
        var relative: String
        var mode: Int
    }

    static func bootEFIFiles() -> [URL] {
        let root = URL(fileURLWithPath: "/System/Volumes/Preboot", isDirectory: true)
        guard let volumes = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return [] }
        return volumes.compactMap { volume in
            let file = volume.appendingPathComponent("System/Library/CoreServices/boot.efi")
            return FileManager.default.isReadableFile(atPath: file.path) ? file : nil
        }.sorted { $0.path < $1.path }
    }

    /// Nur die EFI der Startplatte. Ein anderes Volume mit OpenCore bleibt unberührt.
    static func findESP(mountHint: String?) -> URL? {
        guard let mountHint, !mountHint.isEmpty else { return nil }
        let url = URL(fileURLWithPath: mountHint, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.appendingPathComponent("EFI/OC/OpenCore.efi").path) {
            return url
        }
        return nil
    }

    static func items(on esp: URL) throws -> [Item] {
        let configURL = esp.appendingPathComponent("EFI/OC/config.plist")
        guard let data = try? Data(contentsOf: configURL),
              let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw EFISigner.Failure.message("config.plist fehlt")
        }

        var files: [(String, Int, Bool)] = [
            ("EFI/OC/OpenCore.efi", 0o700, true)
        ]
        let bootX = esp.appendingPathComponent("EFI/BOOT/BOOTx64.efi")
        if FileManager.default.isReadableFile(atPath: bootX.path) {
            files.insert(("EFI/BOOT/BOOTx64.efi", 0o700, true), at: 0)
        }

        let uefi = root["UEFI"] as? [String: Any]
        if let drivers = uefi?["Drivers"] as? [Any] {
            for driver in drivers {
                if let name = driver as? String {
                    if isDisabled(name) { continue }
                    files.append(("EFI/OC/Drivers/\(name)", 0o700, true))
                } else if let dict = driver as? [String: Any] {
                    let enabled = dict["Enabled"] as? Bool ?? true
                    if enabled, let path = dict["Path"] as? String, !isDisabled(path) {
                        files.append(("EFI/OC/Drivers/\(path)", 0o700, true))
                    }
                }
            }
        }

        let misc = root["Misc"] as? [String: Any]
        if let tools = misc?["Tools"] as? [Any] {
            for tool in tools {
                if let dict = tool as? [String: Any] {
                    let enabled = dict["Enabled"] as? Bool ?? true
                    if enabled, let path = dict["Path"] as? String, !isDisabled(path) {
                        files.append(("EFI/OC/Tools/\(path)", 0o700, true))
                    }
                }
            }
        }

        var items: [Item] = []
        var seen = Set<String>()
        for (relative, mode, required) in files {
            let name = (relative as NSString).lastPathComponent
            if name.hasPrefix("._") { continue }
            if seen.contains(relative) { continue }
            seen.insert(relative)
            let url = esp.appendingPathComponent(relative)
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                if required {
                    throw EFISigner.Failure.message("fehlt: \(name)")
                }
                continue
            }
            items.append(Item(source: url, relative: relative, mode: mode))
        }
        return items
    }

    private static func isDisabled(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return path.hasPrefix("#") || name.hasPrefix("#")
    }
}
