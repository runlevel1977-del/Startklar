import AppKit
import SwiftUI

private let desktopWidgetWidth: CGFloat = 220

final class DesktopWidgetPanel: NSPanel {
    private var didPlace = false
    private var allowsResize = false

    init() {
        let host = NSHostingController(rootView: DesktopWidgetView())
        host.sizingOptions = []
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: desktopWidgetWidth, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        contentViewController = host
        title = "Startklar Widget"
        identifier = NSUserInterfaceItemIdentifier("StartklarDesktopWidget")
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor

        NotificationCenter.default.addObserver(self, selector: #selector(savePosition), name: NSWindow.didMoveNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
        guard didPlace, !allowsResize else {
            super.setFrame(frameRect, display: displayFlag)
            return
        }
        if abs(frameRect.height - frame.height) > 0.5 || abs(frameRect.width - frame.width) > 0.5 {
            return
        }
        super.setFrame(frameRect, display: displayFlag)
    }

    override func performClose(_ sender: Any?) {}

    func present() {
        if !didPlace {
            place()
            didPlace = true
            DispatchQueue.main.async { [weak self] in
                self?.fitToContent()
            }
        } else {
            clampOntoScreen()
        }
        orderFrontRegardless()
        invalidateShadow()
    }

    private func place() {
        let size = NSSize(width: desktopWidgetWidth, height: 220)
        setContentSize(size)
        if let saved = WidgetPlacement.load() {
            let top = saved.maxY
            var frame = saved
            frame.size = NSSize(width: desktopWidgetWidth, height: 320)
            frame.origin.y = top - frame.height
            setFrame(frame, display: false)
            clampOntoScreen()
            return
        }
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        setFrame(NSRect(
            x: visible.maxX - size.width - 18,
            y: visible.maxY - size.height - 18,
            width: size.width,
            height: size.height
        ), display: false)
    }

    private func fitToContent() {
        guard let view = contentView else { return }
        view.layoutSubtreeIfNeeded()
        let fit = view.fittingSize
        guard fit.width > 80, fit.height > 80, fit.height < 560 else { return }
        let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
        let size = NSSize(width: desktopWidgetWidth, height: ceil(fit.height))
        allowsResize = true
        setContentSize(size)
        setFrameTopLeftPoint(topLeft)
        allowsResize = false
        contentMinSize = size
        contentMaxSize = size
        clampOntoScreen()
        invalidateShadow()
        WidgetPlacement.save(frame)
    }

    @objc private func savePosition() {
        guard didPlace else { return }
        WidgetPlacement.save(frame)
    }

    @objc private func screenChanged() {
        clampOntoScreen()
        WidgetPlacement.save(frame)
    }

    private func clampOntoScreen() {
        let screens = NSScreen.screens
        guard !screens.isEmpty, frame.width > 1, frame.height > 1 else { return }
        let home = screen ?? screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main ?? screens[0]
        var origin = frame.origin
        let visible = home.visibleFrame
        if visible.intersects(frame) {
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
            if origin != frame.origin {
                setFrameOrigin(origin)
            }
            return
        }
        setFrameOrigin(NSPoint(
            x: visible.maxX - frame.width - 18,
            y: visible.maxY - frame.height - 18
        ))
    }
}

private enum WidgetPlacement {
    private static let key = "desktopWidgetFrame"

    static func load() -> NSRect? {
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        let rect = NSRectFromString(raw)
        guard rect.width > 40, rect.height > 40 else { return nil }
        let onScreen = NSScreen.screens.contains { screen in
            screen.frame.insetBy(dx: -40, dy: -40).intersects(rect)
        }
        return onScreen ? rect : nil
    }

    static func save(_ rect: NSRect) {
        guard rect.width > 40, rect.height > 40 else { return }
        UserDefaults.standard.set(NSStringFromRect(rect), forKey: key)
    }
}

private struct DesktopWidgetView: View {
    @StateObject private var model = DevicesModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("↓ \(model.downText)")
                Spacer(minLength: 8)
                Text("↑ \(model.upText)")
            }
            .font(.system(.title3, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(height: 50)
            .overlay(DragStrip())

            Divider().padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 10) {
                if model.devices.isEmpty {
                    Text(L10n.t("widget.empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.devices) { device in
                    let state = model.states[device.id] ?? DeviceState(on: false, status: "bereit")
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
                                .lineLimit(1)
                        }
                    }
                    .toggleStyle(DeskSwitchStyle())
                }
                Toggle(isOn: Binding(
                    get: { model.efiOn },
                    set: { model.setEFI($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("devices.efiMount"))
                            .font(.body.weight(.medium))
                        Text(L10n.status(model.efiStatus))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .toggleStyle(DeskSwitchStyle())
                backupRow
                signRow
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
        .frame(width: desktopWidgetWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.thinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(0.46))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                )
        }
        .environment(\.colorScheme, .light)
        .onReceive(NotificationCenter.default.publisher(for: .startklarChanged)) { _ in
            model.reload()
        }
    }

    private var backupRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("widget.backup"))
                    .font(.body.weight(.medium))
                Text(L10n.status(model.efiBackupStatus))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L10n.t("widget.backupAction")) {
                model.backupEFI()
            }
            .disabled(model.efiBackupBusy)
        }
    }

    private var signRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                model.signSecureBoot()
            } label: {
                Text(L10n.t("widget.sign"))
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.signBusy || !KeyStore.hasKeys)
            Text(model.signStatus == "bereit" ? "Secure Boot" : L10n.status(model.signStatus))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct DeskSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(configuration.isOn ? Color.blue : Color.white)
                Capsule(style: .continuous)
                    .strokeBorder(Color.black.opacity(configuration.isOn ? 0.08 : 0.18), lineWidth: 1)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .offset(x: configuration.isOn ? 18 : 2)
            }
            .frame(width: 42, height: 26)
            .animation(.easeInOut(duration: 0.15), value: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

private struct DragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragStripView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DragStripView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func isAccessibilityElement() -> Bool { false }
}
