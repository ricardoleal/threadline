import AppKit
import Carbon.HIToolbox
import Foundation

struct HotKeyBinding: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyLabel: String

    var displayString: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel
    }

    static let defaultMod = UInt32(controlKey | optionKey | cmdKey)
    static let defaultToggle = HotKeyBinding(keyCode: UInt32(kVK_ANSI_T), carbonModifiers: defaultMod, keyLabel: "T")
    static let defaultStop = HotKeyBinding(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: defaultMod, keyLabel: "S")
    static let defaultOpen = HotKeyBinding(keyCode: UInt32(kVK_ANSI_L), carbonModifiers: defaultMod, keyLabel: "L")

    static func from(event: NSEvent) -> Result<HotKeyBinding?, HotKeyRecordError> {
        let code = Int(event.keyCode)
        // Standalone modifier keys: ignore
        let modifierKeyCodes: Set<Int> = [
            kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift,
            kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl,
            kVK_CapsLock, kVK_Function
        ]
        if modifierKeyCodes.contains(code) { return .failure(.modifierOnly) }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if code == kVK_Escape && flags.isEmpty {
            return .failure(.cancelled)
        }
        if (code == kVK_Delete || code == kVK_ForwardDelete) && flags.isEmpty {
            return .success(nil)
        }

        let isFunctionKey = Self.functionKeyLabels[code] != nil
        let hasPrimaryModifier = !flags.intersection([.command, .option, .control]).isEmpty
        guard hasPrimaryModifier || isFunctionKey else {
            return .failure(.needsModifier)
        }

        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }

        let label = Self.label(for: code, charactersIgnoringModifiers: event.charactersIgnoringModifiers)
        return .success(HotKeyBinding(keyCode: UInt32(code), carbonModifiers: carbon, keyLabel: label))
    }

    private static let functionKeyLabels: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]

    private static let specialLabels: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ANSI_Period: ".", kVK_ANSI_Comma: ",", kVK_ANSI_Slash: "/",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`"
    ]

    static func label(for keyCode: Int, charactersIgnoringModifiers: String?) -> String {
        if let fn = functionKeyLabels[keyCode] { return fn }
        if let special = specialLabels[keyCode] { return special }
        if let ansi = ansiKeyLabels[keyCode] { return ansi }
        if let chars = charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chars.isEmpty {
            return chars.uppercased()
        }
        return "Key\(keyCode)"
    }

    private static let ansiKeyLabels: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9"
    ]
}

enum HotKeyRecordError: Error, Equatable {
    case modifierOnly
    case cancelled
    case needsModifier
}

enum HotKeyAction: UInt32, CaseIterable {
    case toggleTimer = 1
    case stopTimer = 2
    case openPopover = 3

    var defaultsKey: String {
        switch self {
        case .toggleTimer: "hotKey.toggleTimer"
        case .stopTimer: "hotKey.stopTimer"
        case .openPopover: "hotKey.openPopover"
        }
    }

    var defaultBinding: HotKeyBinding {
        switch self {
        case .toggleTimer: .defaultToggle
        case .stopTimer: .defaultStop
        case .openPopover: .defaultOpen
        }
    }

    var title: String {
        switch self {
        case .toggleTimer: "Start / Pause / Resume"
        case .stopTimer: "Stop timer"
        case .openPopover: "Open Threadline"
        }
    }
}

enum HotKeyPrefs {
    static let enabledKey = "globalShortcutsEnabled"
    private static let clearedMarker = "none"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static func binding(for action: HotKeyAction, defaults: UserDefaults = .standard) -> HotKeyBinding? {
        guard let raw = defaults.string(forKey: action.defaultsKey) else {
            return action.defaultBinding
        }
        if raw == clearedMarker { return nil }
        return try? JSONDecoder().decode(HotKeyBinding.self, from: Data(raw.utf8))
    }

    static func setBinding(_ binding: HotKeyBinding?, for action: HotKeyAction, defaults: UserDefaults = .standard) throws {
        if let binding {
            for other in HotKeyAction.allCases where other != action {
                if let existing = Self.binding(for: other, defaults: defaults),
                   existing.keyCode == binding.keyCode && existing.carbonModifiers == binding.carbonModifiers {
                    throw DuplicateHotKeyError.conflict(other.title)
                }
            }
            let data = try JSONEncoder().encode(binding)
            defaults.set(String(decoding: data, as: UTF8.self), forKey: action.defaultsKey)
        } else {
            defaults.set(clearedMarker, forKey: action.defaultsKey)
        }
    }

    static func resetDefaults(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: enabledKey)
        for action in HotKeyAction.allCases {
            defaults.removeObject(forKey: action.defaultsKey)
        }
    }
}

enum DuplicateHotKeyError: LocalizedError, Equatable {
    case conflict(String)

    var errorDescription: String? {
        switch self {
        case .conflict(let title): "That shortcut is already assigned to \(title)."
        }
    }
}

@MainActor
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    var onAction: ((HotKeyAction) -> Void)?
    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var isSuspended = false
    private static let signature: OSType = 0x5448_4C4E // 'THLN'

    private init() {
        installHandlerIfNeeded()
    }

    func reload(defaults: UserDefaults = .standard) {
        unregisterAll()
        guard !isSuspended, (defaults.object(forKey: HotKeyPrefs.enabledKey) as? Bool ?? true) else { return }
        for action in HotKeyAction.allCases {
            guard let binding = HotKeyPrefs.binding(for: action, defaults: defaults) else { continue }
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.carbonModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[action] = ref
            }
        }
    }

    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        reload()
    }

    var registeredActions: Set<HotKeyAction> {
        Set(hotKeyRefs.keys)
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalHotKeyManager.signature,
                      let action = HotKeyAction(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.onAction?(action)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &handlerRef
        )
    }
}
