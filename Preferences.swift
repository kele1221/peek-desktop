import AppKit
import Carbon.HIToolbox

enum DefaultAction: String {
    case all
    case front
}

enum Preferences {
    private static let defaults = UserDefaults.standard

    static var action: DefaultAction {
        get { DefaultAction(rawValue: defaults.string(forKey: "action") ?? "") ?? .all }
        set { defaults.set(newValue.rawValue, forKey: "action") }
    }

    static var hotKeyCode: UInt32 {
        get { defaults.object(forKey: "hotKeyCode") as? UInt32 ?? 2 }        // D
        set { defaults.set(Int(newValue), forKey: "hotKeyCode") }
    }

    static var hotKeyModifiers: UInt32 {
        get { defaults.object(forKey: "hotKeyMods") as? UInt32 ?? 6400 }     // ⌃⌥⌘
        set { defaults.set(Int(newValue), forKey: "hotKeyMods") }
    }

    static var hotKeyEnabled: Bool {
        get { defaults.object(forKey: "hotKeyEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hotKeyEnabled") }
    }
}

enum KeyFormat {
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        return value
    }

    static func display(keyCode: UInt32, modifiers: UInt32) -> String? {
        guard modifiers != 0 else { return nil }
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + character(for: keyCode)
    }

    static func character(for keyCode: UInt32) -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "?"
        }
        let data = unsafeBitCast(raw, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(data) else { return "?" }
        let layout = unsafeBitCast(bytes, to: UnsafePointer<UCKeyboardLayout>.self)
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 8)
        var length = 0
        let status = UCKeyTranslate(
            layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}
