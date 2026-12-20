import Foundation

enum FirmwareState {
    enum SecureBoot {
        case on
        case off
        case unknown
    }

    private static let globalGUID = "8be4df61-93ca-11d2-aa0d-00e098032b8c"
    private static let imageGUID = "d719b2cb-3d3a-4596-a3bc-dad00e67656f"

    static func secureBoot() -> SecureBoot {
        guard let data = nvramData("\(globalGUID):SecureBoot"), let first = data.first else {
            return .unknown
        }
        return first == 0 ? .off : .on
    }

    static func databaseContains(_ certificate: Data) -> Bool? {
        guard !certificate.isEmpty else { return false }
        guard let db = nvramData("\(imageGUID):db") else { return nil }
        return db.range(of: certificate) != nil
    }

    /// Bei aktivem Secure Boot darf nur signiert werden, wenn dieses Zertifikat in db steht.
    static func signingBlockReason() -> String? {
        switch secureBoot() {
        case .off:
            return nil
        case .unknown:
            return nil
        case .on:
            guard KeyStore.hasKeys, let cert = try? Data(contentsOf: Paths.certDER) else {
                return "kein Schlüssel"
            }
            switch databaseContains(cert) {
            case true:
                return nil
            case false:
                return "Zertifikat fehlt im BIOS"
            case nil:
                return "BIOS-Schlüssel nicht lesbar"
            }
        }
    }

    static func statusText() -> String {
        switch secureBoot() {
        case .off:
            return "Secure Boot aus"
        case .unknown:
            return "Secure Boot unbekannt"
        case .on:
            if let reason = signingBlockReason() {
                return "Secure Boot an, \(reason)"
            }
            return "Secure Boot an, Zertifikat im BIOS"
        }
    }

    private static func nvramData(_ name: String) -> Data? {
        let result = Shell.run("/usr/sbin/nvram", ["-x", name])
        guard result.status == 0 else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: result.stdout, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        if let data = plist[name] as? Data { return data }
        if let text = plist[name] as? String { return Data(text.utf8) }
        return plist.values.first as? Data
    }
}
