import AppKit
import SwiftUI

final class SecureBootModel: ObservableObject {
    @Published var keyStatus = "kein Schlüssel"
    @Published var usbStatus = "bereit"
    @Published var signStatus = "bereit"
    @Published var efiBackupStatus = "bereit"
    @Published var efiStatus = "bereit"
    @Published var firmwareStatus = "Secure Boot unbekannt"
    @Published var watchStatus = ""
    @Published var recoveryStatus = ""
    @Published var backupToTimeMachine = true
    @Published var backupFolder = ""
    @Published var busy = false
    @Published var signBlocked = false
    @Published var sticks: [USBWriter.Stick] = []

    private let progress: Set<String> = [
        "Suche EFI…", "Passwort…", "Packe Zip…", "Verbinde Ziel…", "Kopiere…",
        "Suche Recovery…", "Sichere EFI…", "Prüfe Kopien…", "Schreibe…", "Prüfe erneut…"
    ]

    init() { reload() }

    func reload() {
        let board = SwitchStore.load()
        keyStatus = KeyStore.statusText()
        usbStatus = board.usbStatus
        signStatus = board.signStatus
        efiBackupStatus = board.efiBackupStatus
        efiStatus = board.efiStatus
        firmwareStatus = StatusCache.firmwareStatus
        watchStatus = StatusCache.watchStatus
        recoveryStatus = StatusCache.recoveryStatus
        signBlocked = StatusCache.signingBlockReason != nil
        sticks = StatusCache.sticks
        let config = ConfigStore.load()
        backupToTimeMachine = config.backupToTimeMachine
        backupFolder = config.backupFolder
        busy = progress.contains(board.signStatus) || progress.contains(board.efiBackupStatus)
    }

    func makeKeys(replace: Bool) {
        CommandQueue.enqueue(action: StartklarID.makeKeys, on: replace)
        CommandWorker.shared.processPending()
    }

    func writeUSB(path: String?) {
        CommandQueue.enqueue(action: StartklarID.writeUSB, on: true, path: path)
        CommandWorker.shared.processPending()
    }

    func backupEFI() {
        CommandQueue.enqueue(action: StartklarID.efiBackup, on: true)
        CommandWorker.shared.processPending()
    }

    func sign() {
        if let reason = StatusCache.signingBlockReason {
            signStatus = reason
            var board = SwitchStore.load()
            board.set(action: StartklarID.sign, on: false, status: reason)
            SwitchStore.save(board)
            Reloader.force()
            return
        }
        CommandQueue.enqueue(action: StartklarID.sign, on: true)
        CommandWorker.shared.processPending()
    }

    func saveBackupSettings() {
        var config = ConfigStore.load()
        config.backupToTimeMachine = backupToTimeMachine
        config.backupFolder = backupFolder
        ConfigStore.save(config)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("secure.choose")
        if panel.runModal() == .OK, let url = panel.url {
            backupFolder = url.path
            backupToTimeMachine = false
            saveBackupSettings()
        }
    }
}

struct SecureBootView: View {
    @StateObject private var model = SecureBootModel()
    @State private var confirmReplace = false
    @State private var confirmSign = false
    @State private var chooseStick = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.t("tab.secureBoot"))
                    .font(.title2.weight(.semibold))
                Text(L10n.t("secure.intro"))
                    .foregroundStyle(.secondary)
                Text(L10n.status(model.firmwareStatus))
                    .font(.callout)
                if !model.watchStatus.isEmpty {
                    Text(L10n.status(model.watchStatus))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.red)
                    Text(L10n.t("secure.updateHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                step(1, L10n.t("secure.step1"), model.keyStatus) {
                    if KeyStore.hasKeys {
                        Button(L10n.t("secure.newKey")) { confirmReplace = true }
                    } else {
                        Button(L10n.t("secure.makeKey")) { model.makeKeys(replace: false) }
                    }
                }

                step(2, L10n.t("secure.step2"), model.efiBackupStatus) {
                    Button(L10n.t("secure.backup")) { model.backupEFI() }
                        .disabled(model.busy)
                    Toggle(L10n.t("secure.timeMachine"), isOn: $model.backupToTimeMachine)
                        .onChange(of: model.backupToTimeMachine) { _, _ in model.saveBackupSettings() }
                    if !model.backupToTimeMachine {
                        HStack {
                            Text(model.backupFolder.isEmpty ? L10n.t("secure.noFolder") : model.backupFolder)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                            Button(L10n.t("secure.chooseFolder")) { model.chooseFolder() }
                        }
                    }
                }

                step(3, L10n.t("secure.step3"), model.usbStatus) {
                    Button(L10n.t("secure.writeUSB")) { startUSB() }
                    Text(L10n.t("secure.usbHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                step(4, L10n.t("secure.step4"), L10n.t("secure.biosOff")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("secure.bios1"))
                        Text(L10n.t("secure.bios2"))
                        Text(L10n.t("secure.bios3"))
                        Text(L10n.t("secure.bios4"))
                        Text(L10n.t("secure.bios5"))
                        Text(L10n.t("secure.bios6"))
                        Text(L10n.t("secure.biosReplace"))
                    }
                    .font(.callout)
                }

                step(5, L10n.t("secure.step5"), model.signStatus) {
                    Button(L10n.t("secure.sign")) { confirmSign = true }
                        .disabled(model.busy || !KeyStore.hasKeys || model.signBlocked)
                    Text(L10n.t("secure.signHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(L10n.status(model.recoveryStatus))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                step(6, L10n.t("secure.step6"), L10n.t("secure.afterDone")) {
                    Text(L10n.t("secure.enableHint"))
                        .font(.callout)
                }

                step(7, L10n.t("secure.step7"), L10n.t("secure.updateStatus")) {
                    Text(L10n.t("secure.updateBody"))
                        .font(.callout)
                }

                Text("\(L10n.t("secure.efi")): \(L10n.status(model.efiStatus))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .onReceive(NotificationCenter.default.publisher(for: .startklarChanged)) { _ in
            model.reload()
        }
        .alert(L10n.t("secure.replaceTitle"), isPresented: $confirmReplace) {
            Button(L10n.t("secure.cancel"), role: .cancel) {}
            Button(L10n.t("secure.replace"), role: .destructive) { model.makeKeys(replace: true) }
        } message: {
            Text(L10n.t("secure.replaceMessage"))
        }
        .alert(L10n.t("sign.confirmTitle"), isPresented: $confirmSign) {
            Button(L10n.t("secure.cancel"), role: .cancel) {}
            Button(L10n.t("secure.sign")) { model.sign() }
        } message: {
            Text(L10n.t("sign.confirmApp"))
        }
        .confirmationDialog(L10n.t("secure.chooseStick"), isPresented: $chooseStick, titleVisibility: .visible) {
            ForEach(model.sticks, id: \.path) { stick in
                Button(stick.name) { model.writeUSB(path: stick.path) }
            }
            Button(L10n.t("secure.cancel"), role: .cancel) {}
        }
    }

    private func startUSB() {
        StatusCache.refresh()
        model.reload()
        if model.sticks.count > 1 {
            chooseStick = true
        } else {
            model.writeUSB(path: model.sticks.first?.path)
        }
    }

    private func step(_ number: Int, _ title: String, _ status: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(number)")
                    .font(.headline)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.accentColor.opacity(0.15)))
                Text(title)
                    .font(.headline)
                Spacer()
                Text(L10n.status(status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            content()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }
}
