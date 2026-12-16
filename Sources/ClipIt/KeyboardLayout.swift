import Carbon.HIToolbox

enum KeyboardLayout {
    static func keyCode(for character: Character, fallback: Int) -> Int {
        keyCode(for: character, layoutData: currentLayoutData()) ?? fallback
    }

    static func currentLayoutData() -> Data? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return layoutData(of: source)
    }

    static func layoutData(of source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    static func keyCode(for character: Character, layoutData: Data?) -> Int? {
        guard let layoutData else { return nil }
        let target = String(character).lowercased()

        return layoutData.withUnsafeBytes { raw -> Int? in
            guard let base = raw.baseAddress else { return nil }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            let keyboardType = UInt32(LMGetKbdType())

            for code in 0..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)

                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), 0, keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars
                )

                if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length).lowercased() == target {
                    return code
                }
            }

            return nil
        }
    }
}
