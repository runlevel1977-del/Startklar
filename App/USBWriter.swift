import AppKit
import Foundation

enum USBWriter {
    enum Failure: Error {
        case cancelled
        case message(String)
    }

    struct Stick {
        var name: String
        var path: String
        var fileSystem: String
    }

    static var biosText: String {
        if L10n.language == "en" {
            return """
            Startklar Secure Boot

            This stick contains only the public certificate db.cer.
            The private key stays on the Mac.

            In the BIOS:
            1. Leave Secure Boot Disabled first.
            2. Open Key Management.
            3. Open Authorized Signatures / db.
            4. Choose Append, not Replace.
            5. Open this stick, folder SecureBoot, file db.cer.
            6. Save.
            7. Only then sign OpenCore in Startklar.
            8. When Startklar shows “done, restart”: set Secure Boot to Enabled, mode Custom.

            Replace deletes the existing entries. Without the Microsoft UEFI CA, Windows no longer starts, and the screen often stays black because the graphics card ROM no longer loads.
            Keep the Microsoft entries.
            """
        }
        return """
        Startklar Secure Boot

        Auf diesem Stick liegt nur das öffentliche Zertifikat db.cer.
        Der private Schlüssel bleibt auf dem Mac.

        Im BIOS:
        1. Secure Boot zuerst auf Disabled lassen.
        2. Key Management öffnen.
        3. Authorized Signatures / db öffnen.
        4. Append wählen, nicht Replace.
        5. Diesen Stick öffnen, Ordner SecureBoot, Datei db.cer.
        6. Speichern.
        7. Erst danach in Startklar OpenCore signieren.
        8. Wenn Startklar „fertig, neu starten“ zeigt: Secure Boot auf Enabled, Modus Custom.

        Replace löscht die vorhandenen Einträge. Ohne die Microsoft-UEFI-CA startet Windows nicht mehr, und oft bleibt der Bildschirm schwarz, weil das Grafikkarten-ROM nicht mehr lädt.
        Microsoft-Einträge deshalb behalten.
        """
    }

    static func fatSticks() -> [Stick] {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        var sticks: [Stick] = []
        for url in volumes {
            let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey])
            let removable = values?.volumeIsRemovable == true || values?.volumeIsEjectable == true
            guard removable else { continue }
            let info = Shell.run("/usr/sbin/diskutil", ["info", url.path])
            let fs = filesystem(from: info.text)
            guard isFAT32(fs) else { continue }
            sticks.append(Stick(
                name: values?.volumeName ?? url.lastPathComponent,
                path: url.path,
                fileSystem: fs
            ))
        }
        return sticks
    }

    static func writeCertificate(at chosenPath: String? = nil) throws -> String {
        guard KeyStore.hasKeys else { throw Failure.message("kein Schlüssel") }
        let sticks = fatSticks()
        guard !sticks.isEmpty else { throw Failure.message("kein FAT32-Stick") }
        let stick: Stick
        if let chosenPath, let match = sticks.first(where: { $0.path == chosenPath }) {
            stick = match
        } else if sticks.count == 1 {
            stick = sticks[0]
        } else {
            throw Failure.message("Stick wählen")
        }
        let folder = URL(fileURLWithPath: stick.path, isDirectory: true)
            .appendingPathComponent("SecureBoot", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("db.cer")
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: Paths.certDER, to: target)
        let readme = folder.appendingPathComponent("BIOS.txt")
        try biosText.write(to: readme, atomically: true, encoding: .utf8)

        let forbidden = [
            folder.appendingPathComponent("db.key"),
            URL(fileURLWithPath: stick.path).appendingPathComponent("db.key"),
            folder.appendingPathComponent("db.crt")
        ]
        for url in forbidden where FileManager.default.fileExists(atPath: url.path) {
            throw Failure.message("privater Schlüssel auf dem Stick")
        }
        let written = try Data(contentsOf: target)
        let source = try Data(contentsOf: Paths.certDER)
        guard written == source else { throw Failure.message("Zertifikat auf dem Stick stimmt nicht") }
        return stick.name
    }

    static func isFAT32(_ fs: String) -> Bool {
        let value = fs.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.localizedCaseInsensitiveContains("ExFAT") { return false }
        if value.localizedCaseInsensitiveContains("FAT32") { return true }
        if value.caseInsensitiveCompare("MS-DOS FAT32") == .orderedSame { return true }
        return false
    }

    private static func filesystem(from text: String) -> String {
        var personality = ""
        var bundle = ""
        var visible = ""
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("File System Personality:") {
                personality = value
            } else if trimmed.hasPrefix("Type (Bundle):") {
                bundle = value
            } else if trimmed.hasPrefix("Name (User Visible):") {
                visible = value
            }
        }
        if !personality.isEmpty { return personality }
        if !visible.isEmpty { return visible }
        return bundle
    }
}
