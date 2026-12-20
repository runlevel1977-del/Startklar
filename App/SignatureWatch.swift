import Foundation

enum SignatureWatch {
    static func unsignedFiles() -> [String] {
        guard KeyStore.hasKeys else { return [] }
        var names: [String] = []
        for boot in OpenCoreFiles.bootEFIFiles() + RecoveryFiles.bootEFIFiles() {
            if !isSigned(boot) {
                let recovery = boot.path.localizedCaseInsensitiveContains("recovery")
                names.append(recovery ? "Recovery boot.efi" : "boot.efi")
            }
        }
        if let partition = EFIMounter.findBootPartition(),
           let mount = partition.mountPoint, !mount.isEmpty,
           let esp = OpenCoreFiles.findESP(mountHint: mount) {
            let openCore = esp.appendingPathComponent("EFI/OC/OpenCore.efi")
            if FileManager.default.isReadableFile(atPath: openCore.path), !isSigned(openCore) {
                names.append("OpenCore.efi")
            }
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    static func warningText() -> String? {
        let names = unsignedFiles()
        guard !names.isEmpty else { return nil }
        return "Unsigniert: \(names.joined(separator: ", "))"
    }

    static func isSigned(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), PEFile.isPE(data) else { return false }
        do {
            try EFISigner.verify(data, certPEM: Paths.certPEM)
            return true
        } catch {
            return false
        }
    }
}
