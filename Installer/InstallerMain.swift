import AppKit
import SwiftUI

final class InstallerDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = NSHostingController(rootView: InstallerView())
        let window = NSWindow(contentViewController: host)
        window.title = "Startklar"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 420, height: 280))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct InstallerView: View {
    @State private var language = "de"
    @State private var message = ""
    @State private var installing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Startklar")
                .font(.title.weight(.semibold))
            Text(text("intro"))
                .foregroundStyle(.secondary)
            Picker(text("language"), selection: $language) {
                Text("Deutsch").tag("de")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
            Text(text("hint"))
                .font(.callout)
                .foregroundStyle(.secondary)
            if !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(message == text("done") ? Color.secondary : Color.red)
            }
            Spacer()
            HStack {
                Spacer()
                Button(text("install")) { install() }
                    .disabled(installing)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420, height: 280)
    }

    private func text(_ key: String) -> String {
        let german = [
            "intro": "Sprache wählen, danach installieren.",
            "language": "Sprache",
            "hint": "Startklar bleibt danach oben in der Menüleiste und das Widget auf dem Schreibtisch.",
            "install": "Installieren",
            "done": "Installiert.",
            "missing": "Die App fehlt im Installer.",
            "failed": "Installation fehlgeschlagen."
        ]
        let english = [
            "intro": "Choose a language, then install.",
            "language": "Language",
            "hint": "Startklar then stays in the menu bar at the top, and the widget stays on the desktop.",
            "install": "Install",
            "done": "Installed.",
            "missing": "The app is missing from the installer.",
            "failed": "Installation failed."
        ]
        return (language == "en" ? english : german)[key] ?? key
    }

    private func install() {
        installing = true
        message = ""
        do {
            try Installer.install(language: language)
            message = text("done")
            NSWorkspace.shared.open(Installer.destination)
            NSApp.terminate(nil)
        } catch Installer.Failure.missingApp {
            message = text("missing")
        } catch {
            message = text("failed")
        }
        installing = false
    }
}

enum Installer {
    enum Failure: Error {
        case missingApp
        case failed
    }

    static var destination: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Startklar.app")
    }

    static func install(language: String) throws {
        guard let source = Bundle.main.url(forResource: "Startklar", withExtension: "app") else {
            throw Failure.missingApp
        }
        quitRunningApp()
        let apps = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        try writeLanguage(language == "en" ? "en" : "de")
        let register = Process()
        register.executableURL = URL(fileURLWithPath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        register.arguments = ["-f", destination.path]
        try register.run()
        register.waitUntilExit()
    }

    private static func writeLanguage(_ language: String) throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Startklar", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("config.json")
        var object: [String: Any] = [
            "devices": [],
            "launchAtLogin": true,
            "backupToTimeMachine": true,
            "backupFolder": ""
        ]
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object = existing
        }
        object["language"] = language
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func quitRunningApp() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        task.arguments = ["-f", "Startklar.app/Contents/MacOS/Startklar"]
        try? task.run()
        task.waitUntilExit()
    }
}

@main
enum InstallerMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = InstallerDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
