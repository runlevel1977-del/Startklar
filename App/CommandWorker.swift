import Foundation
import os

private let workerLog = Logger(subsystem: "app.startklar", category: "worker")

final class CommandWorker {
    static let shared = CommandWorker()
    private let queue = DispatchQueue(label: "app.startklar.commands")
    private var timer: Timer?
    private var source: DispatchSourceFileSystemObject?
    private var directoryFD: Int32 = -1
    private var backupRunning = false
    private var signRunning = false
    private let backupProgress: Set<String> = [
        "Suche EFI…", "Passwort…", "Packe Zip…", "Verbinde Ziel…", "Kopiere…"
    ]
    private let signProgress: Set<String> = [
        "Suche EFI…", "Passwort…", "Suche Recovery…", "Sichere EFI…", "Prüfe Kopien…", "Schreibe…", "Prüfe erneut…"
    ]

    func start() {
        try? Paths.ensure()
        var board = SwitchStore.load()
        if backupProgress.contains(board.efiBackupStatus) {
            board.set(action: StartklarID.efiBackup, on: false, status: "unterbrochen")
        }
        if signProgress.contains(board.signStatus) {
            board.set(action: StartklarID.sign, on: false, status: "unterbrochen")
        } else if board.signStatus.hasPrefix("fertig,") {
            board.set(action: StartklarID.sign, on: false, status: "bereit")
        }
        board.keyStatus = KeyStore.statusText()
        if let partition = EFIMounter.findBootPartition() {
            if let path = partition.mountPoint, !path.isEmpty {
                board.set(action: StartklarID.efi, on: true, status: "gemountet: \(path)")
            } else if board.efiStatus == "EFI nicht gefunden" {
                board.set(action: StartklarID.efi, on: false, status: "bereit")
            }
        }
        SwitchStore.save(board)
        Reloader.force()
        queue.async { [weak self] in
            StatusCache.refresh()
            var latest = SwitchStore.load()
            if let warning = StatusCache.watchStatus.isEmpty ? nil : StatusCache.watchStatus {
                latest.set(action: StartklarID.sign, on: false, status: warning)
            } else if latest.signStatus.hasPrefix("Unsigniert:") {
                latest.set(action: StartklarID.sign, on: false, status: "bereit")
            }
            SwitchStore.save(latest)
            Reloader.force()
            self?.processPending()
        }
        watch()
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.processPending()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func processPending() {
        queue.async { [weak self] in
            self?.drain()
        }
    }

    private func watch() {
        directoryFD = open(Paths.commands.path, O_EVTONLY)
        guard directoryFD >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: directoryFD,
            eventMask: [.write, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.drain()
        }
        source.resume()
        self.source = source
    }

    private func drain() {
        var seen = Set<String>()
        for command in CommandQueue.drain() {
            if command.action == StartklarID.sign || command.action == StartklarID.efiBackup || command.action == StartklarID.writeUSB {
                if seen.contains(command.action) { continue }
                seen.insert(command.action)
            }
            handle(command)
        }
    }

    private func handle(_ command: PendingCommand) {
        if let id = StartklarID.wakeID(from: command.action) {
            wake(id: id, turnOn: command.on)
            return
        }
        switch command.action {
        case StartklarID.efi:
            efi(turnOn: command.on)
        case StartklarID.efiBackup:
            backupEFI()
        case StartklarID.sign:
            signSecureBoot()
        case StartklarID.makeKeys:
            makeKeys(replace: command.on)
        case StartklarID.writeUSB:
            writeUSB(path: command.path)
        default:
            workerLog.error("Unbekannte Aktion \(command.action, privacy: .public)")
        }
    }

    private func wake(id: String, turnOn: Bool) {
        let action = StartklarID.wake(id)
        guard turnOn else {
            update(action, on: false, status: "bereit")
            return
        }
        let device = ConfigStore.load().devices.first { $0.id == id }
        let mac = device?.mac ?? ""
        guard MACAddress.bytes(from: mac) != nil else {
            update(action, on: false, status: "keine MAC-Adresse")
            return
        }
        do {
            try WakeOnLan.send(mac: mac)
            update(action, on: true, status: "gesendet")
        } catch {
            workerLog.error("WoL \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            update(action, on: false, status: "fehlgeschlagen")
        }
    }

    private func efi(turnOn: Bool) {
        guard turnOn else {
            update(StartklarID.efi, on: false, status: "Hänge aus…")
            guard let partition = EFIMounter.findBootPartition() else {
                update(StartklarID.efi, on: false, status: "bereit")
                return
            }
            guard let path = partition.mountPoint, !path.isEmpty else {
                update(StartklarID.efi, on: false, status: "bereit")
                return
            }
            do {
                try EFIMounter.unmount(device: partition.device)
                update(StartklarID.efi, on: false, status: "ausgehängt")
            } catch EFIError.cancelled {
                update(StartklarID.efi, on: true, status: "gemountet: \(path)")
            } catch {
                update(StartklarID.efi, on: true, status: "Aushängen fehlgeschlagen")
            }
            return
        }
        update(StartklarID.efi, on: true, status: "Suche EFI…")
        guard let partition = EFIMounter.findBootPartition() else {
            update(StartklarID.efi, on: false, status: "EFI nicht gefunden")
            return
        }
        if let path = partition.mountPoint, !path.isEmpty {
            update(StartklarID.efi, on: true, status: "bereits gemountet: \(path)")
            return
        }
        update(StartklarID.efi, on: true, status: "Passwort…")
        do {
            let path = try EFIMounter.mount(device: partition.device)
            update(StartklarID.efi, on: true, status: "gemountet: \(path)")
        } catch EFIError.cancelled {
            update(StartklarID.efi, on: false, status: "abgebrochen")
        } catch {
            update(StartklarID.efi, on: false, status: "fehlgeschlagen")
        }
    }

    private func backupEFI() {
        guard !backupRunning else { return }
        backupRunning = true
        defer { backupRunning = false }
        do {
            let name = try EFIBackup.run(
                progress: { update(StartklarID.efiBackup, on: true, status: $0) },
                mounted: { update(StartklarID.efi, on: true, status: "gemountet: \($0)") }
            )
            update(StartklarID.efiBackup, on: false, status: "gesichert: \(name)")
        } catch EFIBackup.Failure.cancelled {
            update(StartklarID.efiBackup, on: false, status: "abgebrochen")
        } catch EFIBackup.Failure.empty {
            update(StartklarID.efiBackup, on: false, status: "EFI ist leer")
        } catch EFIBackup.Failure.message(let message) {
            update(StartklarID.efiBackup, on: false, status: message)
        } catch {
            update(StartklarID.efiBackup, on: false, status: "fehlgeschlagen")
        }
    }

    private func signSecureBoot() {
        guard !signRunning else { return }
        if let reason = FirmwareState.signingBlockReason() {
            update(StartklarID.sign, on: false, status: reason)
            return
        }
        signRunning = true
        defer { signRunning = false }
        do {
            try SecureBootSign.run(
                progress: { update(StartklarID.sign, on: true, status: $0) },
                mounted: { update(StartklarID.efi, on: true, status: "gemountet: \($0)") }
            )
            let recovery = RecoveryFiles.bootEFIFiles().isEmpty ? "fertig, Recovery nicht gefunden" : "fertig, neu starten"
            StatusCache.refresh()
            update(StartklarID.sign, on: false, status: recovery)
        } catch SecureBootSign.Failure.cancelled {
            update(StartklarID.sign, on: false, status: "abgebrochen")
        } catch SecureBootSign.Failure.message(let message) {
            update(StartklarID.sign, on: false, status: message)
        } catch EFISigner.Failure.message(let message) {
            update(StartklarID.sign, on: false, status: message)
        } catch {
            workerLog.error("Signieren: \(String(describing: error), privacy: .public)")
            update(StartklarID.sign, on: false, status: "fehlgeschlagen")
        }
    }

    private func makeKeys(replace: Bool) {
        do {
            try KeyStore.create(replaceExisting: replace)
            StatusCache.refresh()
            update(StartklarID.makeKeys, on: false, status: "Schlüssel vorhanden")
        } catch KeyStore.Failure.message(let message) {
            update(StartklarID.makeKeys, on: false, status: message)
        } catch {
            update(StartklarID.makeKeys, on: false, status: "fehlgeschlagen")
        }
    }

    private func writeUSB(path: String?) {
        do {
            let name = try USBWriter.writeCertificate(at: path)
            StatusCache.refresh()
            update(StartklarID.writeUSB, on: false, status: "geschrieben: \(name)")
        } catch USBWriter.Failure.message(let message) {
            update(StartklarID.writeUSB, on: false, status: message)
        } catch {
            update(StartklarID.writeUSB, on: false, status: "fehlgeschlagen")
        }
    }

    private func update(_ action: String, on: Bool, status: String) {
        var board = SwitchStore.load()
        board.set(action: action, on: on, status: status)
        SwitchStore.save(board)
        Reloader.force()
    }
}
