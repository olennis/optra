import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// 기본값: ⌥Tab
    static let `default` = Shortcut(keyCode: UInt32(kVK_Tab), carbonModifiers: UInt32(optionKey))

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    init(event: NSEvent) {
        var mods: UInt32 = 0
        if event.modifierFlags.contains(.command) { mods |= UInt32(cmdKey) }
        if event.modifierFlags.contains(.option) { mods |= UInt32(optionKey) }
        if event.modifierFlags.contains(.control) { mods |= UInt32(controlKey) }
        if event.modifierFlags.contains(.shift) { mods |= UInt32(shiftKey) }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: mods)
    }

    var modifierSymbols: [String] {
        var s: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { s.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { s.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { s.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { s.append("⌘") }
        return s
    }

    var keySymbols: [String] { modifierSymbols + [KeyNames.name(for: keyCode)] }
    var display: String { keySymbols.joined() }

    // MARK: 저장

    static func load(_ slot: HotKeySlot = .switcher) -> Shortcut {
        guard let data = UserDefaults.standard.data(forKey: slot.defaultsKey),
              let value = try? JSONDecoder().decode(Shortcut.self, from: data) else { return slot.defaultShortcut }
        return value
    }

    func save(_ slot: HotKeySlot = .switcher) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: slot.defaultsKey)
        }
    }
}

/// Unmouse 가 쓰는 전역 단축키 종류
enum HotKeySlot: UInt32, CaseIterable {
    case switcher = 1   // 윈도우 선택기
    case hints = 2      // 클릭 힌트
    case scroll = 3     // 키보드 스크롤
    case nextDisplay = 4 // 다음 디스플레이에서 윈도우 선택기
    case previousDesktop = 5 // 왼쪽 데스크탑(Space)으로 — 세 손가락 오른쪽 쓸기
    case nextDesktop = 6     // 오른쪽 데스크탑(Space)으로 — 세 손가락 왼쪽 쓸기

    var defaultsKey: String {
        switch self {
        case .switcher: "shortcut"
        case .hints: "hintShortcut"
        case .scroll: "scrollShortcut"
        case .nextDisplay: "nextDisplayShortcut"
        case .previousDesktop: "previousDesktopShortcut"
        case .nextDesktop: "nextDesktopShortcut"
        }
    }

    var defaultShortcut: Shortcut {
        switch self {
        case .switcher: .default                                                        // ⌥Tab
        case .hints: Shortcut(keyCode: UInt32(kVK_ANSI_F), carbonModifiers: UInt32(optionKey)) // ⌥F
        case .scroll: Shortcut(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: UInt32(optionKey)) // ⌥J
        case .nextDisplay: Shortcut(keyCode: UInt32(kVK_ANSI_Grave), carbonModifiers: UInt32(optionKey)) // ⌥`
        // ⌥← 는 단어 이동, ⌥⌘← 는 브라우저 탭 전환과 겹쳐서 ⌃⌘ 를 쓴다.
        case .previousDesktop: Shortcut(keyCode: UInt32(kVK_LeftArrow), carbonModifiers: UInt32(controlKey | cmdKey))   // ⌃⌘←
        case .nextDesktop: Shortcut(keyCode: UInt32(kVK_RightArrow), carbonModifiers: UInt32(controlKey | cmdKey))      // ⌃⌘→
        }
    }

    var title: String {
        switch self {
        case .switcher: L10n.text("Open Window Switcher")
        case .hints: L10n.text("Show Click Hints")
        case .scroll: L10n.text("Keyboard Scroll Mode")
        case .nextDisplay: L10n.text("Switch to Next Display")
        case .previousDesktop: L10n.text("Previous Desktop")
        case .nextDesktop: L10n.text("Next Desktop")
        }
    }
}

enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Tab: "⇥", kVK_Space: "Space", kVK_Return: "↩", kVK_Escape: "⎋", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    static func name(for keyCode: UInt32) -> String {
        if let s = special[Int(keyCode)] { return s }
        // 한글 입력 상태에서도 영문 키 이름이 나오도록 ASCII 배열 기준으로 변환한다.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(keyCode)" }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = layoutData.withUnsafeBytes { ptr -> OSStatus in
            UCKeyTranslate(ptr.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode),
                           UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }

    /// 수정 키(⌥ 등)를 함께 눌렀을 때 지금 키보드 배열에서 실제로 입력되는 것.
    /// 한글 입력 중이면 함께 쓰는 영문 배열을 기준으로 한다. 데드 키면 text 가 비고 isDeadKey 가 true.
    static func typed(keyCode: UInt32, carbonModifiers: UInt32) -> (text: String, isDeadKey: Bool, layoutID: String?)? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        var layoutID: String?
        if let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) {
            layoutID = Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let modifierState = (carbonModifiers >> 8) & 0xFF
        let status = layoutData.withUnsafeBytes { ptr -> OSStatus in
            UCKeyTranslate(ptr.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode),
                           UInt16(kUCKeyActionDown), modifierState, UInt32(LMGetKbdType()),
                           0, &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr else { return nil }
        return (String(utf16CodeUnits: chars, count: length), length == 0 && deadKeys != 0, layoutID)
    }
}

/// 시스템 전역 단축키 (Carbon). 별도 권한이 필요 없다.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var handlers: [HotKeySlot: () -> Void] = [:]
    private(set) var current: [HotKeySlot: Shortcut] = [:]
    private var refs: [HotKeySlot: EventHotKeyRef] = [:]
    private var handlerInstalled = false

    @discardableResult
    func register(_ shortcut: Shortcut, for slot: HotKeySlot) -> Bool {
        installHandlerIfNeeded()
        unregister(slot)
        let id = EventHotKeyID(signature: OSType(0x4B50_4C54) /* 'KPLT' */, id: slot.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            Log.hotkey.error("register failed slot=\(slot.defaultsKey, privacy: .public) status=\(status)")
            return false
        }
        refs[slot] = ref
        current[slot] = shortcut
        return true
    }

    func unregister(_ slot: HotKeySlot) {
        if let ref = refs[slot] { UnregisterEventHotKey(ref) }
        refs[slot] = nil
        current[slot] = nil
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let slot = HotKeySlot(rawValue: id.id) {
                DispatchQueue.main.async { HotKeyCenter.shared.handlers[slot]?() }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

extension Shortcut {
    /// 메뉴 항목 오른쪽에 시스템 방식으로 붙일 키. 제목 뒤에 공백으로 붙이던 표기와 달리 오른쪽 정렬되고,
    /// VoiceOver 도 "Option-Tab" 처럼 다른 메뉴와 같은 방식으로 읽는다. 표현할 수 없는 키면 nil.
    var menuKeyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
        var modifiers: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        let functionKeys: [Int: Int] = [
            kVK_Tab: 0x09, kVK_Space: 0x20, kVK_Return: 0x0D, kVK_Escape: 0x1B, kVK_Delete: 0x08,
            kVK_ForwardDelete: NSDeleteFunctionKey, kVK_LeftArrow: NSLeftArrowFunctionKey,
            kVK_RightArrow: NSRightArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
            kVK_Home: NSHomeFunctionKey, kVK_End: NSEndFunctionKey, kVK_PageUp: NSPageUpFunctionKey, kVK_PageDown: NSPageDownFunctionKey,
            kVK_F1: NSF1FunctionKey, kVK_F2: NSF2FunctionKey, kVK_F3: NSF3FunctionKey, kVK_F4: NSF4FunctionKey,
            kVK_F5: NSF5FunctionKey, kVK_F6: NSF6FunctionKey, kVK_F7: NSF7FunctionKey, kVK_F8: NSF8FunctionKey,
            kVK_F9: NSF9FunctionKey, kVK_F10: NSF10FunctionKey, kVK_F11: NSF11FunctionKey, kVK_F12: NSF12FunctionKey,
        ]
        if let code = functionKeys[Int(keyCode)], let scalar = UnicodeScalar(code) {
            return (String(Character(scalar)), modifiers)
        }
        let name = KeyNames.name(for: keyCode)
        guard name.count == 1 else { return nil }
        return (name.lowercased(), modifiers)
    }
}
