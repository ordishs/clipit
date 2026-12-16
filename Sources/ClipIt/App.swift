import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: ClipStore!
    private var monitor: ClipboardMonitor!
    private var controller: PanelController!
    private var hotKey: HotKey?
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = ClipStore(directory: support.appendingPathComponent("ClipIt", isDirectory: true))

        monitor = ClipboardMonitor { [weak self] candidate in
            guard let self else { return }
            let app = NSWorkspace.shared.frontmostApplication
            let isSelf = app?.bundleIdentifier == Bundle.main.bundleIdentifier
            self.store.add(candidate, sourceBundleID: isSelf ? nil : app?.bundleIdentifier, sourceName: isSelf ? nil : app?.localizedName)
        }
        monitor.poll()
        monitor.start()

        controller = PanelController(store: store, monitor: monitor)

        registerHotKey()

        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.registerHotKey()
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipIt")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if hotKey == nil {
            let alert = NSAlert()
            alert.messageText = "Shift-Command-V is unavailable"
            alert.informativeText = "Another app already uses this shortcut. Quit it or change its shortcut, then relaunch ClipIt."
            alert.runModal()
        }
    }

    private func registerHotKey() {
        hotKey = nil
        let code = KeyboardLayout.keyCode(for: "v", fallback: kVK_ANSI_V)
        hotKey = HotKey(keyCode: code, modifiers: cmdKey | shiftKey) { [weak self] in
            self?.controller.toggle()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.show()
        return false
    }

    static func menuTitle(version: String?) -> String {
        guard let version, !version.isEmpty else { return "ClipIt" }
        return "ClipIt \(version)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let heading = menu.addItem(withTitle: Self.menuTitle(version: version), action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(.separator())

        let show = menu.addItem(withTitle: "Show Clipboard History", action: #selector(showHistory), keyEquivalent: "v")
        show.keyEquivalentModifierMask = [.command, .shift]
        show.target = self

        menu.addItem(.separator())

        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off

        if !AXIsProcessTrusted() {
            let access = menu.addItem(withTitle: "Grant Accessibility Access to Paste…", action: #selector(requestAccess), keyEquivalent: "")
            access.target = self
        }

        let clear = menu.addItem(withTitle: "Clear History", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ClipIt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func showHistory() {
        controller.show()
    }

    static func loginItemFailureText(_ error: Error) -> String {
        """
        \(error.localizedDescription)

        macOS refused the change. Open System Settings > General > Login Items, \
        remove any old ClipIt entry, then add ClipIt with the + button.
        """
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp

        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not change Launch at Login"
            alert.informativeText = Self.loginItemFailureText(error)
            alert.addButton(withTitle: "Open Login Items Settings")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
            return
        }

        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func requestAccess() {
        requestAccessibilityAccess()
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear all clipboard history?"
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { store.clear() }
    }
}

func requestAccessibilityAccess() {
    AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)

    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
        NSWorkspace.shared.open(url)
    }
}

@main
struct ClipItMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
