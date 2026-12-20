import Foundation

enum KeyStore {
    enum Failure: Error {
        case message(String)
    }

    static var hasKeys: Bool {
        FileManager.default.isReadableFile(atPath: Paths.keyPEM.path)
            && FileManager.default.isReadableFile(atPath: Paths.certPEM.path)
            && FileManager.default.isReadableFile(atPath: Paths.certDER.path)
    }

    static func statusText() -> String {
        hasKeys ? "Schlüssel vorhanden" : "kein Schlüssel"
    }

    /// Erzeugt ein neues Schlüsselpaar. Ein vorhandener Schlüssel wird nur nach ausdrücklicher Bestätigung ersetzt.
    static func create(replaceExisting: Bool) throws {
        try Paths.ensure()
        if hasKeys, !replaceExisting {
            throw Failure.message("Schlüssel existiert schon")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-keys-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let key = temp.appendingPathComponent("db.key")
        let crt = temp.appendingPathComponent("db.crt")
        let cer = temp.appendingPathComponent("db.cer")
        let created = Shell.run("/usr/bin/openssl", [
            "req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-days", "3650",
            "-keyout", key.path,
            "-out", crt.path,
            "-subj", "/CN=Startklar Secure Boot/"
        ])
        guard created.status == 0 else {
            throw Failure.message("Schlüssel erzeugen fehlgeschlagen")
        }
        let converted = Shell.run("/usr/bin/openssl", [
            "x509", "-in", crt.path, "-outform", "der", "-out", cer.path
        ])
        guard converted.status == 0 else {
            throw Failure.message("Zertifikat schreiben fehlgeschlagen")
        }

        if hasKeys {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let archive = Paths.backups.appendingPathComponent("keys-\(stamp)", isDirectory: true)
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: Paths.keyPEM, to: archive.appendingPathComponent("db.key"))
            try FileManager.default.copyItem(at: Paths.certPEM, to: archive.appendingPathComponent("db.crt"))
            try FileManager.default.copyItem(at: Paths.certDER, to: archive.appendingPathComponent("db.cer"))
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.appendingPathComponent("db.key").path)
        }

        try replace(from: key, to: Paths.keyPEM, mode: 0o600)
        try replace(from: crt, to: Paths.certPEM, mode: 0o644)
        try replace(from: cer, to: Paths.certDER, mode: 0o644)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Paths.keys.path)
        DispatchQueue.global(qos: .utility).async {
            Paths.excludeKeysFromBackup()
        }
        EFIBackup.pruneBackups()
    }

    static func identity() throws -> X509.Identity {
        let der = try Data(contentsOf: Paths.certDER)
        return try X509.parse(der)
    }

    private static func replace(from: URL, to: URL, mode: Int) throws {
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.copyItem(at: from, to: to)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: to.path)
    }
}
