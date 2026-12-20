import Darwin
import Foundation

enum StartklarID {
    static let efi = "efi"
    static let efiBackup = "efi-backup"
    static let sign = "sign"
    static let makeKeys = "make-keys"
    static let writeUSB = "write-usb"

    static func wake(_ id: String) -> String { "wake:\(id)" }

    static func wakeID(from action: String) -> String? {
        guard action.hasPrefix("wake:") else { return nil }
        let id = String(action.dropFirst(5))
        return id.isEmpty ? nil : id
    }
}

enum Paths {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Startklar", isDirectory: true)
    }

    static var net: URL { directory.appendingPathComponent("net.json") }
    static var switches: URL { directory.appendingPathComponent("switches.json") }
    static var config: URL { directory.appendingPathComponent("config.json") }
    static var lock: URL { directory.appendingPathComponent("instance.lock") }
    static var keys: URL { directory.appendingPathComponent("keys", isDirectory: true) }
    static var staging: URL { directory.appendingPathComponent("staging", isDirectory: true) }
    static var backups: URL { directory.appendingPathComponent("backups", isDirectory: true) }

    static var commands: URL {
        directory.appendingPathComponent("commands", isDirectory: true)
    }

    static var keyPEM: URL { keys.appendingPathComponent("db.key") }
    static var certPEM: URL { keys.appendingPathComponent("db.crt") }
    static var certDER: URL { keys.appendingPathComponent("db.cer") }

    static func ensure() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: keys, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: keys.path)
        if FileManager.default.fileExists(atPath: keyPEM.path) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyPEM.path)
        }
    }

    static func excludeKeysFromBackup() {
        let name = "com.apple.metadata:com_apple_backup_excludeItem"
        let value = Array("com.apple.backupd".utf8)
        for url in [keys, keyPEM] where FileManager.default.fileExists(atPath: url.path) {
            value.withUnsafeBytes { buffer in
                _ = setxattr(url.path, name, buffer.baseAddress, buffer.count, 0, 0)
            }
        }
    }
}

enum JSONFile {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func save<T: Encodable>(_ value: T, to url: URL) {
        try? Paths.ensure()
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}

struct NetSample: Codable, Sendable {
    var downBps: Double
    var upBps: Double
    var at: Date
}

struct DeviceState: Codable, Sendable {
    var on: Bool
    var status: String
}

struct SwitchBoard: Codable, Sendable {
    var devices: [String: DeviceState]
    var efiOn: Bool
    var efiStatus: String
    var efiBackupStatus: String
    var signStatus: String
    var keyStatus: String
    var usbStatus: String

    static let initial = SwitchBoard(
        devices: [:],
        efiOn: false,
        efiStatus: "bereit",
        efiBackupStatus: "bereit",
        signStatus: "bereit",
        keyStatus: "kein Schlüssel",
        usbStatus: "bereit"
    )

    mutating func device(_ id: String) -> DeviceState {
        devices[id] ?? DeviceState(on: false, status: "bereit")
    }

    mutating func setDevice(_ id: String, on: Bool, status: String) {
        devices[id] = DeviceState(on: on, status: status)
    }

    mutating func set(action: String, on: Bool, status: String) {
        if let id = StartklarID.wakeID(from: action) {
            setDevice(id, on: on, status: status)
            return
        }
        switch action {
        case StartklarID.efi:
            efiOn = on
            efiStatus = status
        case StartklarID.efiBackup:
            efiBackupStatus = status
        case StartklarID.sign:
            signStatus = status
        case StartklarID.makeKeys:
            keyStatus = status
        case StartklarID.writeUSB:
            usbStatus = status
        default:
            break
        }
    }
}

struct WakeDevice: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var name: String
    var mac: String
}

struct AppConfig: Codable, Sendable {
    var devices: [WakeDevice]
    var launchAtLogin: Bool
    var backupToTimeMachine: Bool
    var backupFolder: String
    var language: String

    static let initial = AppConfig(
        devices: [],
        launchAtLogin: true,
        backupToTimeMachine: true,
        backupFolder: "",
        language: "de"
    )

    init(devices: [WakeDevice], launchAtLogin: Bool, backupToTimeMachine: Bool, backupFolder: String, language: String) {
        self.devices = devices
        self.launchAtLogin = launchAtLogin
        self.backupToTimeMachine = backupToTimeMachine
        self.backupFolder = backupFolder
        self.language = language == "en" ? "en" : "de"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        devices = try container.decode([WakeDevice].self, forKey: .devices)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        backupToTimeMachine = try container.decode(Bool.self, forKey: .backupToTimeMachine)
        backupFolder = try container.decode(String.self, forKey: .backupFolder)
        let stored = try container.decodeIfPresent(String.self, forKey: .language) ?? "de"
        language = stored == "en" ? "en" : "de"
    }

    private enum CodingKeys: String, CodingKey {
        case devices, launchAtLogin, backupToTimeMachine, backupFolder, language
    }
}

struct PendingCommand: Codable, Sendable {
    var action: String
    var on: Bool
    var path: String? = nil
}

enum NetStore {
    static func load() -> NetSample? {
        JSONFile.load(NetSample.self, from: Paths.net)
    }

    static func save(_ sample: NetSample) {
        JSONFile.save(sample, to: Paths.net)
    }
}

enum SwitchStore {
    static func load() -> SwitchBoard {
        JSONFile.load(SwitchBoard.self, from: Paths.switches) ?? .initial
    }

    static func save(_ board: SwitchBoard) {
        JSONFile.save(board, to: Paths.switches)
    }
}

enum ConfigStore {
    static func load() -> AppConfig {
        JSONFile.load(AppConfig.self, from: Paths.config) ?? .initial
    }

    static func save(_ config: AppConfig) {
        JSONFile.save(config, to: Paths.config)
    }
}

enum CommandQueue {
    static func enqueue(action: String, on: Bool, path: String? = nil) {
        let stamp = String(format: "%013.0f", Date().timeIntervalSince1970 * 1000)
        let url = Paths.commands
            .appendingPathComponent("\(stamp)-\(UUID().uuidString)")
            .appendingPathExtension("json")
        JSONFile.save(PendingCommand(action: action, on: on, path: path), to: url)
    }

    static func drain() -> [PendingCommand] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: Paths.commands,
            includingPropertiesForKeys: nil
        ) else { return [] }
        let files = urls
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var commands: [PendingCommand] = []
        for url in files {
            if let command = JSONFile.load(PendingCommand.self, from: url) {
                commands.append(command)
            }
            try? FileManager.default.removeItem(at: url)
        }
        return commands
    }
}

enum MACAddress {
    static func bytes(from raw: String) -> [UInt8]? {
        let hex = raw.uppercased().filter(\.isHexDigit)
        guard hex.count == 12 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}

enum RateFormat {
    static func string(_ bytesPerSecond: Double) -> String {
        var amount = max(0, bytesPerSecond) * 8
        let units = ["bit/s", "Kbit/s", "Mbit/s", "Gbit/s"]
        var index = 0
        while amount >= 1000, index < units.count - 1 {
            amount /= 1000
            index += 1
        }
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = index == 0 ? 0 : 1
        formatter.maximumFractionDigits = index == 0 ? 0 : 1
        let number = formatter.string(from: NSNumber(value: amount)) ?? "0"
        return "\(number) \(units[index])"
    }
}
