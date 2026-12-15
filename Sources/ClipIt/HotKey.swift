import Carbon.HIToolbox

private var hotKeyActions: [UInt32: () -> Void] = [:]
private var handlerInstalled = false
private var nextHotKeyID: UInt32 = 1

final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32

    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                hotKeyActions[hotKeyID.id]?()
                return noErr
            }, 1, &spec, nil, nil)
            guard status == noErr else { return nil }
            handlerInstalled = true
        }

        id = nextHotKeyID
        nextHotKeyID += 1
        hotKeyActions[id] = action

        let hotKeyID = EventHotKeyID(signature: OSType(0x434C4950), id: id)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)

        guard status == noErr else {
            hotKeyActions[id] = nil
            return nil
        }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        hotKeyActions[id] = nil
    }
}
