import Foundation

enum StatusCache {
    private static let lock = NSLock()
    private static var firmware = "Secure Boot unbekannt"
    private static var watch = ""
    private static var recovery = "Recovery gerade nicht lesbar"
    private static var block: String?
    private static var usb: [USBWriter.Stick] = []

    static var firmwareStatus: String {
        lock.lock(); defer { lock.unlock() }
        return firmware
    }

    static var watchStatus: String {
        lock.lock(); defer { lock.unlock() }
        return watch
    }

    static var recoveryStatus: String {
        lock.lock(); defer { lock.unlock() }
        return recovery
    }

    static var signingBlockReason: String? {
        lock.lock(); defer { lock.unlock() }
        return block
    }

    static var sticks: [USBWriter.Stick] {
        lock.lock(); defer { lock.unlock() }
        return usb
    }

    static func refresh() {
        let firmwareText = FirmwareState.statusText()
        let watchText = SignatureWatch.warningText() ?? ""
        let recoveryText = RecoveryFiles.bootEFIFiles().isEmpty ? "Recovery gerade nicht lesbar" : "Recovery gefunden"
        let blockReason = FirmwareState.signingBlockReason()
        let found = USBWriter.fatSticks()
        lock.lock()
        firmware = firmwareText
        watch = watchText
        recovery = recoveryText
        block = blockReason
        usb = found
        lock.unlock()
    }
}
