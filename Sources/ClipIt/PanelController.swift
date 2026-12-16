import ApplicationServices
import AppKit
import Carbon.HIToolbox
import SwiftUI

final class FloatingPanel: NSPanel {
    var onResign: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    static func make(content: NSView, size: NSSize) -> FloatingPanel {
        let panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        return panel
    }
}

final class PanelController {
    private let store: ClipStore
    private let monitor: ClipboardMonitor
    private var panel: FloatingPanel?
    private var model: PanelModel?
    private var keyMonitor: Any?
    private var returnHeld = false

    init(store: ClipStore, monitor: ClipboardMonitor) {
        self.store = store
        self.monitor = monitor
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        guard !isVisible else { return }

        let target = NSWorkspace.shared.frontmostApplication
        let name = target?.bundleIdentifier == Bundle.main.bundleIdentifier ? "" : (target?.localizedName ?? "")
        let model = PanelModel(store: store, targetAppName: name)
        model.onPaste = { [weak self] item in self?.paste(item) }
        self.model = model

        let host = NSHostingView(rootView: HistoryView(model: model))
        let size = host.fittingSize

        let panel = FloatingPanel.make(content: host, size: size)
        panel.onResign = { [weak self] in self?.hide() }

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + frame.height * 0.08))
        }

        self.panel = panel
        panel.makeKeyAndOrderFront(nil)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func hide() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        returnHeld = false
        panel?.onResign = nil
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let panel, panel.isKeyWindow, let model else { return event }

        if event.type == .keyUp {
            guard event.keyCode == 36 || event.keyCode == 76, returnHeld else { return event }

            returnHeld = false
            model.pasteSelected()

            return nil
        }

        switch event.keyCode {
        case 125:
            model.move(1)
        case 126:
            model.move(-1)
        case 36, 76:
            if let text = panel.firstResponder as? NSTextView, text.hasMarkedText() { return event }
            returnHeld = true
        case 53:
            hide()
        case 51 where event.modifierFlags.contains(.command):
            model.deleteSelected()
        default:
            return event
        }

        return nil
    }

    private func paste(_ item: ClipItem) {
        hide()

        guard PasteboardWriter.write(item, store: store, to: .general) else {
            NSLog("ClipIt: could not write item to pasteboard")
            return
        }

        monitor.skipCurrentContents()
        store.moveToTop(item.id)

        guard AXIsProcessTrusted() else {
            NSLog("ClipIt: Accessibility access missing, item left on clipboard")
            requestAccessibilityAccess()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let key = CGKeyCode(KeyboardLayout.keyCode(for: "v", fallback: kVK_ANSI_V))
            let source = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }
}
