import Foundation
import os

private let backupLog = Logger(subsystem: "app.startklar", category: "efi-backup")

enum EFIBackup {
    enum Failure: Error {
        case empty
        case cancelled
        case message(String)
    }

    private static let folderName = "efi backup"
    private static let junk: Set<String> = [
        ".Trashes", ".fseventsd", ".Spotlight-V100", ".TemporaryItems", ".DS_Store", ".apdisk"
    ]

    static func run(progress: (String) -> Void, mounted: (String) -> Void) throws -> String {
        progress("Suche EFI…")
        guard let partition = EFIMounter.findBootPartition() else {
            throw Failure.message("EFI nicht gefunden")
        }
        let mountPath: String
        if let path = partition.mountPoint, !path.isEmpty {
            mountPath = path
        } else {
            progress("Passwort…")
            do {
                mountPath = try EFIMounter.mount(device: partition.device)
            } catch EFIError.cancelled {
                throw Failure.cancelled
            } catch {
                backupLog.error("EFI mount: \(String(describing: error), privacy: .public)")
                throw Failure.message("EFI mounten fehlgeschlagen")
            }
        }
        mounted(mountPath)

        progress("Packe Zip…")
        let zip = try makeZip(mountPath: mountPath)
        try addExtraFiles(OpenCoreFiles.bootEFIFiles() + RecoveryFiles.bootEFIFiles(), to: zip)
        defer { try? FileManager.default.removeItem(at: zip) }

        progress("Verbinde Ziel…")
        let folder = try destinationFolder()
        progress("Kopiere…")
        let target = folder.appendingPathComponent(zip.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        do {
            try FileManager.default.copyItem(at: zip, to: target)
        } catch {
            backupLog.error("Kopie: \(String(describing: error), privacy: .public)")
            throw Failure.message("Kopieren fehlgeschlagen")
        }
        return zip.lastPathComponent
    }

    static func makeLocalSafetyCopy(mountPath: String, extraFiles: [URL] = []) throws -> URL {
        let zip = try makeZip(mountPath: mountPath)
        try addExtraFiles(extraFiles, to: zip)
        let stamp = zip.deletingPathExtension().lastPathComponent
        let target = Paths.backups.appendingPathComponent("\(stamp).zip")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: zip, to: target)
        try? FileManager.default.removeItem(at: zip)
        pruneBackups()
        return target
    }

    static func pruneBackups(keep: Int = 8) {
        let files = ((try? FileManager.default.contentsOfDirectory(
            at: Paths.backups,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []).sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left > right
        }
        let efiZips = files.filter { $0.lastPathComponent.hasPrefix("efi-") && $0.pathExtension == "zip" }
        for url in efiZips.dropFirst(keep) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func addExtraFiles(_ files: [URL], to zip: URL) throws {
        guard !files.isEmpty else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-extra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var names: [String] = []
        for (index, file) in files.enumerated() {
            let name = "extra-\(index)-\(file.lastPathComponent)"
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(name))
            names.append(name)
        }
        let result = Shell.run("/usr/bin/zip", ["-q", zip.path] + names, directory: folder)
        guard result.status == 0 else {
            throw Failure.message("boot.efi sichern fehlgeschlagen")
        }
    }

    private static func makeZip(mountPath: String) throws -> URL {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: mountPath)) ?? []
        let items = names.filter { !junk.contains($0) }.sorted()
        guard !items.isEmpty else { throw Failure.empty }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let zip = FileManager.default.temporaryDirectory
            .appendingPathComponent("efi-\(formatter.string(from: Date())).zip")
        try? FileManager.default.removeItem(at: zip)

        let result = Shell.run(
            "/usr/bin/zip",
            ["-r", "-y", "-q", zip.path, "--"] + items,
            directory: URL(fileURLWithPath: mountPath, isDirectory: true)
        )
        guard result.status == 0, FileManager.default.fileExists(atPath: zip.path) else {
            backupLog.error("zip: \(result.text, privacy: .public)")
            throw Failure.message("Zip fehlgeschlagen")
        }
        return zip
    }

    private static func destinationFolder() throws -> URL {
        let config = ConfigStore.load()
        if !config.backupToTimeMachine {
            let path = config.backupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { throw Failure.message("kein Sicherungsordner") }
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
                throw Failure.message("Sicherungsordner fehlt")
            }
            guard FileManager.default.isWritableFile(atPath: folder.path) else {
                throw Failure.message("Sicherungsordner nicht beschreibbar")
            }
            return folder
        }
        return try timeMachineFolder()
    }

    private struct Destination {
        var name: String
        var networkURL: String?
        var mountPoint: String?
    }

    private static func timeMachineFolder() throws -> URL {
        let found = timeMachineDestinations()
        let network = found.filter { $0.networkURL != nil }
        let destinations = network.isEmpty ? found : network
        guard !destinations.isEmpty else {
            throw Failure.message("Time Machine nicht eingerichtet")
        }
        for destination in destinations {
            if let volume = mountedVolume(for: destination) {
                return try folder(on: volume)
            }
        }
        for (index, destination) in destinations.enumerated() {
            if let url = destination.networkURL {
                _ = Shell.run("/usr/bin/open", [url])
                let wait: TimeInterval = index == destinations.count - 1 ? 25 : 15
                if let volume = waitForVolume(for: destination, seconds: wait) {
                    return try folder(on: volume)
                }
            } else if let point = destination.mountPoint {
                let volume = URL(fileURLWithPath: point, isDirectory: true)
                if isUsable(volume) {
                    return try folder(on: volume)
                }
            }
        }
        throw Failure.message("Time Machine nicht erreichbar")
    }

    private static func timeMachineDestinations() -> [Destination] {
        let result = Shell.run("/usr/bin/tmutil", ["destinationinfo"])
        let parsed = parseDestinationInfo(result.text)
        if !parsed.isEmpty { return parsed }
        return destinationsFromPlist()
    }

    private static func parseDestinationInfo(_ text: String) -> [Destination] {
        var destinations: [Destination] = []
        var fields: [String: String] = [:]
        func flush() {
            let name = fields["Name"] ?? ""
            let network = fields["URL"]
            let mount = fields["Mount Point"]
            let kind = fields["Kind"] ?? ""
            let isNetwork = network?.lowercased().hasPrefix("smb://") == true
                || network?.lowercased().hasPrefix("afp://") == true
            let isLocal = kind == "Local" && mount?.isEmpty == false
            if isNetwork || isLocal {
                let share = shareName(from: network)
                destinations.append(Destination(
                    name: name.isEmpty ? (share ?? "") : name,
                    networkURL: isNetwork ? network : nil,
                    mountPoint: mount
                ))
            }
            fields = [:]
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("====") {
                flush()
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty {
                fields[String(key)] = String(value)
            }
        }
        flush()
        return destinations
    }

    private static func destinationsFromPlist() -> [Destination] {
        let file = URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")
        guard let data = try? Data(contentsOf: file),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let items = root["Destinations"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let network = item["NetworkURL"] as? String, !network.isEmpty else { return nil }
            return Destination(name: shareName(from: network) ?? "", networkURL: network, mountPoint: nil)
        }
    }

    private static func shareName(from urlString: String?) -> String? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        let last = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        return last.isEmpty ? nil : last
    }

    private static func waitForVolume(for destination: Destination, seconds: TimeInterval) -> URL? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let volume = mountedVolume(for: destination) { return volume }
            Thread.sleep(forTimeInterval: 1)
        }
        return mountedVolume(for: destination)
    }

    private static func mountedVolume(for destination: Destination) -> URL? {
        let wanted = volumeNames(for: destination)
        guard !wanted.isEmpty else { return nil }
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey],
            options: []
        ) ?? []
        for url in volumes {
            guard isUsable(url) else { continue }
            let name = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
            if wanted.contains(where: { volumeName($0, matches: name) }) {
                return url
            }
        }
        return nil
    }

    private static func volumeName(_ wanted: String, matches volume: String) -> Bool {
        if volume == wanted { return true }
        guard volume.hasPrefix(wanted), volume.count > wanted.count else { return false }
        let next = volume[volume.index(volume.startIndex, offsetBy: wanted.count)]
        return next == "-" || next == " "
    }

    private static func volumeNames(for destination: Destination) -> [String] {
        var names: [String] = []
        if let share = shareName(from: destination.networkURL) { names.append(share) }
        if !destination.name.isEmpty, !names.contains(destination.name) {
            names.append(destination.name)
        }
        return names
    }

    private static func isUsable(_ url: URL) -> Bool {
        let path = url.path
        if path.contains("/.timemachine") { return false }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        return FileManager.default.isWritableFile(atPath: path)
    }

    private static func folder(on volume: URL) throws -> URL {
        let folder = volume.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            backupLog.error("Ordner: \(String(describing: error), privacy: .public)")
            throw Failure.message("Sicherungsordner fehlt")
        }
        return folder
    }
}
