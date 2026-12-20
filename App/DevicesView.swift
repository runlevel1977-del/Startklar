import AppKit
import SwiftUI

final class DevicesModel: ObservableObject {
    @Published var date = Date()
    @Published var downText = "—"
    @Published var upText = "—"
    @Published var devices: [WakeDevice] = []
    @Published var states: [String: DeviceState] = [:]
    @Published var efiOn = false
    @Published var efiStatus = "bereit"
    @Published var efiBackupStatus = "bereit"
    @Published var efiBackupBusy = false
    @Published var signStatus = "bereit"
    @Published var signBusy = false
    @Published var launchAtLogin = true
    @Published var language = "de"
    @Published var newName = ""
    @Published var newMAC = ""

    private let backupProgress: Set<String> = [
        "Suche EFI…", "Passwort…", "Packe Zip…", "Verbinde Ziel…", "Kopiere…"
    ]
    private let signProgress: Set<String> = [
        "Suche EFI…", "Passwort…", "Suche Recovery…", "Sichere EFI…", "Prüfe Kopien…", "Schreibe…", "Prüfe erneut…"
    ]

    init() {
        reload()
    }

    func reload() {
        date = Date()
        let net = NetStore.load()
        let fresh = net.map { Date().timeIntervalSince($0.at) < 8 } ?? false
        downText = fresh ? RateFormat.string(net?.downBps ?? 0) : "—"
        upText = fresh ? RateFormat.string(net?.upBps ?? 0) : "—"
        let config = ConfigStore.load()
        devices = config.devices
        launchAtLogin = config.launchAtLogin
        language = config.language
        let board = SwitchStore.load()
        states = board.devices
        efiOn = board.efiOn
        efiStatus = board.efiStatus
        efiBackupStatus = board.efiBackupStatus
        signStatus = board.signStatus
        if efiBackupBusy, !backupProgress.contains(board.efiBackupStatus) {
            efiBackupBusy = false
        }
        if signBusy, !signProgress.contains(board.signStatus) {
            signBusy = false
        }
    }

    func setWake(_ device: WakeDevice, on: Bool) {
        states[device.id] = DeviceState(on: on, status: on ? "sende…" : "bereit")
        CommandQueue.enqueue(action: StartklarID.wake(device.id), on: on)
        CommandWorker.shared.processPending()
    }

    func setEFI(_ on: Bool) {
        efiOn = on
        CommandQueue.enqueue(action: StartklarID.efi, on: on)
        CommandWorker.shared.processPending()
    }

    func backupEFI() {
        guard !efiBackupBusy else { return }
        efiBackupBusy = true
        efiBackupStatus = "Suche EFI…"
        var board = SwitchStore.load()
        board.set(action: StartklarID.efiBackup, on: true, status: "Suche EFI…")
        SwitchStore.save(board)
        CommandQueue.enqueue(action: StartklarID.efiBackup, on: true)
        CommandWorker.shared.processPending()
    }

    func signSecureBoot() {
        guard !signBusy else { return }
        if let reason = StatusCache.signingBlockReason {
            signStatus = reason
            var board = SwitchStore.load()
            board.set(action: StartklarID.sign, on: false, status: reason)
            SwitchStore.save(board)
            Reloader.force()
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.t("sign.confirmTitle")
        alert.informativeText = L10n.t("sign.confirmWidget")
        alert.addButton(withTitle: L10n.t("secure.sign"))
        alert.addButton(withTitle: L10n.t("secure.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        signBusy = true
        signStatus = "Suche EFI…"
        var board = SwitchStore.load()
        board.set(action: StartklarID.sign, on: true, status: "Suche EFI…")
        SwitchStore.save(board)
        CommandQueue.enqueue(action: StartklarID.sign, on: true)
        CommandWorker.shared.processPending()
    }

    func addDevice() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let mac = newMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, MACAddress.bytes(from: mac) != nil else { return }
        var config = ConfigStore.load()
        config.devices.append(WakeDevice(id: UUID().uuidString, name: name, mac: mac))
        ConfigStore.save(config)
        newName = ""
        newMAC = ""
        reload()
    }

    func update(_ device: WakeDevice, name: String, mac: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMAC = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, MACAddress.bytes(from: cleanMAC) != nil else { return }
        var config = ConfigStore.load()
        guard let index = config.devices.firstIndex(where: { $0.id == device.id }) else { return }
        config.devices[index].name = cleanName
        config.devices[index].mac = cleanMAC
        ConfigStore.save(config)
        reload()
        Reloader.force()
    }

    func remove(_ device: WakeDevice) {
        var config = ConfigStore.load()
        config.devices.removeAll { $0.id == device.id }
        ConfigStore.save(config)
        reload()
    }

    func saveLogin() {
        var config = ConfigStore.load()
        config.launchAtLogin = launchAtLogin
        ConfigStore.save(config)
        if launchAtLogin {
            LoginItem.install()
        } else {
            LoginItem.remove()
        }
    }

    func saveLanguage() {
        guard ConfigStore.load().language != language else { return }
        L10n.setLanguage(language)
    }

    var macHint: String? {
        hint(for: newMAC)
    }

    func hint(for mac: String) -> String? {
        let text = mac.trimmingCharacters(in: .whitespaces)
        if text.isEmpty || MACAddress.bytes(from: text) != nil { return nil }
        return L10n.t("devices.macIncomplete")
    }
}

struct DevicesView: View {
    @StateObject private var model = DevicesModel()
    @State private var editing: WakeDevice?
    @State private var editName = ""
    @State private var editMAC = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(model.date, format: .dateTime.hour().minute())
                    .font(.system(size: 42, weight: .medium, design: .rounded))
                    .monospacedDigit()
                Text(model.date, format: Date.FormatStyle(date: .complete, time: .omitted).locale(L10n.locale))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                HStack(spacing: 22) {
                    Text("↓ \(model.downText)")
                    Text("↑ \(model.upText)")
                }
                .font(.system(.title2, design: .rounded).monospacedDigit())

                Divider()
                Text(L10n.t("devices.wake"))
                    .font(.headline)
                if model.devices.isEmpty {
                    Text(L10n.t("devices.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.devices) { device in
                    deviceRow(device)
                }

                Divider()
                Text(L10n.t("devices.new"))
                    .font(.headline)
                TextField(L10n.t("devices.namePlaceholder"), text: $model.newName)
                TextField(L10n.t("devices.macPlaceholder"), text: $model.newMAC)
                if let hint = model.macHint {
                    Text(hint).font(.caption).foregroundStyle(.red)
                }
                Button(L10n.t("devices.add")) { model.addDevice() }
                    .disabled(model.newName.trimmingCharacters(in: .whitespaces).isEmpty || MACAddress.bytes(from: model.newMAC) == nil)

                Divider()
                Toggle(isOn: Binding(
                    get: { model.efiOn },
                    set: { model.setEFI($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("devices.efiMount"))
                        Text(L10n.status(model.efiStatus))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Toggle(L10n.t("devices.launchAtLogin"), isOn: $model.launchAtLogin)
                    .onChange(of: model.launchAtLogin) { _, _ in model.saveLogin() }

                Picker(L10n.t("devices.language"), selection: $model.language) {
                    Text("Deutsch").tag("de")
                    Text("English").tag("en")
                }
                .pickerStyle(.segmented)
                .onChange(of: model.language) { _, _ in model.saveLanguage() }

                Text(L10n.t("devices.help"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .environment(\.locale, L10n.locale)
        .onReceive(NotificationCenter.default.publisher(for: .startklarChanged)) { _ in
            model.reload()
        }
        .sheet(item: $editing) { device in
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.t("devices.editTitle"))
                    .font(.headline)
                TextField(L10n.t("devices.namePlaceholder"), text: $editName)
                TextField(L10n.t("devices.macPlaceholder"), text: $editMAC)
                if let hint = model.hint(for: editMAC) {
                    Text(hint).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button(L10n.t("devices.cancel")) { editing = nil }
                    Button(L10n.t("devices.save")) {
                        model.update(device, name: editName, mac: editMAC)
                        editing = nil
                    }
                    .disabled(editName.trimmingCharacters(in: .whitespaces).isEmpty || MACAddress.bytes(from: editMAC) == nil)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    private func deviceRow(_ device: WakeDevice) -> some View {
        let state = model.states[device.id] ?? DeviceState(on: false, status: "bereit")
        return HStack {
            Toggle(isOn: Binding(
                get: { state.on },
                set: { model.setWake(device, on: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.body.weight(.medium))
                    Text(L10n.status(state.status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            Button(L10n.t("devices.edit")) {
                editName = device.name
                editMAC = device.mac
                editing = device
            }
            .buttonStyle(.borderless)
            Button(L10n.t("devices.remove")) { model.remove(device) }
                .buttonStyle(.borderless)
        }
    }
}
