import Foundation

enum SecureBootSign {
    enum Failure: Error {
        case cancelled
        case message(String)
    }

    private struct InstallItem {
        var staged: URL
        var original: URL
        var destination: URL
        var mode: Int
        var stagedHash: String
        var originalHash: String
    }

    /// Signiert zuerst nur Kopien. Die laufende EFI und boot.efi werden erst geschrieben, wenn jede Kopie die Firmware-Prüfung besteht.
    static func run(progress: (String) -> Void, mounted: (String) -> Void) throws {
        guard KeyStore.hasKeys else { throw Failure.message("kein Schlüssel") }
        if let reason = FirmwareState.signingBlockReason() {
            throw Failure.message(reason)
        }
        let identity = try KeyStore.identity()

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
                throw Failure.message("EFI mounten fehlgeschlagen")
            }
        }
        mounted(mountPath)

        guard let esp = OpenCoreFiles.findESP(mountHint: mountPath) else {
            throw Failure.message("OpenCore nicht auf der Start-EFI")
        }

        progress("Suche Recovery…")
        do {
            try RecoveryFiles.mountIfNeeded()
        } catch EFIError.cancelled {
            throw Failure.cancelled
        }

        progress("Sichere EFI…")
        let boots = OpenCoreFiles.bootEFIFiles()
        guard !boots.isEmpty else { throw Failure.message("boot.efi nicht gefunden") }
        let recoveries = RecoveryFiles.bootEFIFiles()
        let safety = try EFIBackup.makeLocalSafetyCopy(
            mountPath: esp.path,
            extraFiles: boots + recoveries
        )

        progress("Prüfe Kopien…")
        try? FileManager.default.removeItem(at: Paths.staging)
        try FileManager.default.createDirectory(at: Paths.staging, withIntermediateDirectories: true)
        let originals = Paths.staging.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)

        var installs: [InstallItem] = []
        let items = try OpenCoreFiles.items(on: esp)
        for item in items {
            installs.append(try stage(
                source: item.source,
                relative: item.relative,
                destination: item.source,
                mode: item.mode,
                identity: identity,
                originals: originals
            ))
        }

        for (index, boot) in boots.enumerated() {
            installs.append(try stage(
                source: boot,
                relative: "boot-\(index).efi",
                destination: boot,
                mode: 0o644,
                identity: identity,
                originals: originals
            ))
        }
        for (index, boot) in recoveries.enumerated() {
            installs.append(try stage(
                source: boot,
                relative: "recovery-\(index).efi",
                destination: boot,
                mode: 0o644,
                identity: identity,
                originals: originals
            ))
        }

        progress("Schreibe…")
        do {
            try install(installs)
        } catch Failure.cancelled {
            throw Failure.cancelled
        } catch {
            throw Failure.message("Schreiben fehlgeschlagen. Sicherung: \(safety.lastPathComponent)")
        }

        progress("Prüfe erneut…")
        for item in installs {
            let live = try Data(contentsOf: item.destination)
            do {
                try EFISigner.verify(live, certPEM: Paths.certPEM)
            } catch {
                throw Failure.message("Prüfung nach dem Schreiben fehlgeschlagen. Sicherung: \(safety.lastPathComponent)")
            }
        }
        _ = Shell.run("/bin/sync", [])
    }

    private static func stage(
        source: URL,
        relative: String,
        destination: URL,
        mode: Int,
        identity: X509.Identity,
        originals: URL
    ) throws -> InstallItem {
        let original = try Data(contentsOf: source)
        guard PEFile.isPE(original) else {
            throw Failure.message("keine EFI-Datei: \(source.lastPathComponent)")
        }
        let signed = try EFISigner.signAndVerify(
            original,
            identity: identity,
            keyPEM: Paths.keyPEM,
            certPEM: Paths.certPEM
        )
        let staged = Paths.staging.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        try signed.write(to: staged, options: .atomic)
        try EFISigner.verify(try Data(contentsOf: staged), certPEM: Paths.certPEM)
        let backup = originals.appendingPathComponent(relative.replacingOccurrences(of: "/", with: "_"))
        try original.write(to: backup, options: .atomic)
        return InstallItem(
            staged: staged,
            original: backup,
            destination: destination,
            mode: mode,
            stagedHash: try FileHash.sha256(of: staged),
            originalHash: try FileHash.sha256(of: backup)
        )
    }

    private static func install(_ items: [InstallItem]) throws {
        var script = [
            "#!/bin/bash",
            "set -euo pipefail",
            "WORK=\"${1:?}\"",
            "rollback() {",
            "  status=$?",
            "  if [ \"$status\" -eq 0 ]; then return 0; fi"
        ]
        for (index, item) in items.enumerated() {
            let dest = shellQuote(item.destination.path)
            script.append("  /bin/cp \"$WORK/original-\(index)\" \(dest).startklar-old")
            script.append("  /bin/mv -f \(dest).startklar-old \(dest)")
            script.append("  actual=$(/usr/bin/shasum -a 256 \(dest) | /usr/bin/awk '{print $1}')")
            script.append("  [ \"$actual\" = \(shellQuote(item.originalHash)) ]")
        }
        script.append("}")
        script.append("trap rollback EXIT")
        for (index, item) in items.enumerated() {
            let dest = shellQuote(item.destination.path)
            let mode = String(item.mode, radix: 8)
            script.append("actual=$(/usr/bin/shasum -a 256 \"$WORK/staged-\(index)\" | /usr/bin/awk '{print $1}')")
            script.append("[ \"$actual\" = \(shellQuote(item.stagedHash)) ]")
            script.append("/bin/cp \"$WORK/staged-\(index)\" \(dest).startklar-new")
            script.append("/bin/chmod \(mode) \(dest).startklar-new")
            script.append("/usr/bin/cmp -s \"$WORK/staged-\(index)\" \(dest).startklar-new")
        }
        for item in items {
            let dest = shellQuote(item.destination.path)
            script.append("/bin/mv -f \(dest).startklar-new \(dest)")
        }
        for (index, item) in items.enumerated() {
            let dest = shellQuote(item.destination.path)
            script.append("/usr/bin/cmp -s \"$WORK/staged-\(index)\" \(dest)")
        }
        script.append("/bin/sync")
        script.append("trap - EXIT")

        let scriptURL = Paths.staging.appendingPathComponent("install.sh")
        let body = script.joined(separator: "\n") + "\n"
        try body.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        let scriptHash = FileHash.sha256(Data(body.utf8))

        var launcher = [
            "set -euo pipefail",
            "WORK=$(/usr/bin/mktemp -d /tmp/startklar-root.XXXXXX)",
            "/bin/chmod 700 \"$WORK\"",
            "/bin/cp \(shellQuote(scriptURL.path)) \"$WORK/install.sh\"",
            "actual=$(/usr/bin/shasum -a 256 \"$WORK/install.sh\" | /usr/bin/awk '{print $1}')",
            "[ \"$actual\" = \(shellQuote(scriptHash)) ]"
        ]
        for (index, item) in items.enumerated() {
            launcher.append("/bin/cp \(shellQuote(item.staged.path)) \"$WORK/staged-\(index)\"")
            launcher.append("actual=$(/usr/bin/shasum -a 256 \"$WORK/staged-\(index)\" | /usr/bin/awk '{print $1}')")
            launcher.append("[ \"$actual\" = \(shellQuote(item.stagedHash)) ]")
            launcher.append("/bin/cp \(shellQuote(item.original.path)) \"$WORK/original-\(index)\"")
            launcher.append("actual=$(/usr/bin/shasum -a 256 \"$WORK/original-\(index)\" | /usr/bin/awk '{print $1}')")
            launcher.append("[ \"$actual\" = \(shellQuote(item.originalHash)) ]")
        }
        launcher.append("/bin/bash \"$WORK/install.sh\" \"$WORK\"")
        launcher.append("/bin/rm -rf \"$WORK\"")
        let launcherBody = launcher.joined(separator: "\n")

        let prompt = "Startklar schreibt die geprüften, signierten EFI-Dateien. Secure Boot erst einschalten, wenn die App fertig meldet."
        let apple = "do shell script \"/bin/bash -c \" & quoted form of \(appleString(launcherBody)) with administrator privileges with prompt \(appleString(prompt))"
        let result = Shell.run("/usr/bin/osascript", ["-e", apple])
        if result.status != 0 {
            if EFIMounter.isCancelled(result.text) {
                throw Failure.cancelled
            }
            throw Failure.message("Schreiben fehlgeschlagen")
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
