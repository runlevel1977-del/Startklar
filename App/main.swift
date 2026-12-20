import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var boardWindow: NSWindow?
    private var desktopWidget: DesktopWidgetPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard InstanceLock.acquire() else {
            NSApp.terminate(nil)
            return
        }
        try? Paths.ensure()
        if !FileManager.default.fileExists(atPath: Paths.config.path) {
            ConfigStore.save(.initial)
        }
        let config = ConfigStore.load()
        if config.launchAtLogin {
            LoginItem.install()
        } else {
            LoginItem.remove()
        }
        setupMenu()
        showDesktopWidget()
        if !CommandLine.arguments.contains("--desktop") {
            showBoard()
        }
        NetworkMonitor.shared.start()
        CommandWorker.shared.start()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .startklarChanged, object: nil)
        DispatchQueue.global(qos: .utility).async {
            Paths.excludeKeysFromBackup()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showBoard()
        showDesktopWidget()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        showDesktopWidget()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === boardWindow else { return }
        DispatchQueue.main.async { [weak self] in
            self?.showDesktopWidget()
        }
    }

    private func setupMenu() {
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        }
        guard let item = statusItem else { return }
        if let button = item.button {
            button.image = Self.markSymbol()
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = "Startklar"
        }
        let menu = NSMenu()
        let open = NSMenuItem(title: L10n.t("menu.open"), action: #selector(showBoard), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)
        let widget = NSMenuItem(title: L10n.t("menu.widget"), action: #selector(showDesktopWidget), keyEquivalent: "")
        widget.target = self
        menu.addItem(widget)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L10n.t("menu.quit"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
    }

    @objc private func languageChanged() {
        setupMenu()
        boardWindow?.title = "Startklar"
    }

    private static func markSymbol() -> NSImage {
        let point = NSSize(width: 18, height: 18)
        let image = NSImage(size: point)
        image.lockFocus()
        NSColor.black.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 14, height: 14))
        ring.lineWidth = 1.6
        ring.stroke()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 5, y: 9))
        check.line(to: NSPoint(x: 8, y: 6))
        check.line(to: NSPoint(x: 13, y: 12))
        check.lineWidth = 1.8
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        check.stroke()
        image.unlockFocus()
        image.isTemplate = true
        return image
    }

    @objc func showBoard() {
        if boardWindow == nil {
            let host = NSHostingController(rootView: MainView())
            let window = NSWindow(contentViewController: host)
            window.title = "Startklar"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            window.setContentSize(NSSize(width: 580, height: 760))
            window.center()
            boardWindow = window
        }
        boardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        showDesktopWidget()
    }

    @objc func showDesktopWidget() {
        if desktopWidget == nil {
            desktopWidget = DesktopWidgetPanel()
        }
        desktopWidget?.present()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

enum InstanceLock {
    private static var fd: Int32 = -1

    static func acquire() -> Bool {
        try? Paths.ensure()
        fd = open(Paths.lock.path, O_CREAT | O_RDWR, 0o644)
        if fd < 0 { return true }
        return flock(fd, LOCK_EX | LOCK_NB) == 0
    }
}

@main
enum StartklarMain {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            SelfCheck.run()
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
