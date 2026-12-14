import AppKit
import Carbon.HIToolbox

/// 트랙패드 세 손가락 좌우 쓸기처럼 옆 데스크탑(Space)으로 넘어간다.
///
/// 공개 API 로는 Space 를 바꿀 수 없고, 비공개 API 로 직접 바꾸면 Dock 이 상태를 놓쳐 화면이 꼬인다.
/// 그래서 시스템의 "왼쪽/오른쪽 Space 로 이동" 단축키(기본 ⌃← / ⌃→)를 대신 눌러 준다.
/// 사용자가 그 단축키를 바꿨어도 지금 설정된 조합을 읽어 보내고, 꺼져 있으면 보내는 동안만 잠깐 켠다.
/// 전환 애니메이션도 스와이프할 때와 똑같이 시스템이 그린다.
enum DesktopSwitcher {
    enum Direction {
        case left, right

        var symbolicHotKey: Int32 { self == .left ? 79 : 81 }
        var fallbackKeyCode: UInt16 { UInt16(self == .left ? kVK_LeftArrow : kVK_RightArrow) }
    }

    /// 키 이벤트를 보내려면 손쉬운 사용 권한이 필요하다. 권한이 없으면 false.
    @MainActor @discardableResult
    static func move(_ direction: Direction) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let hotKey = direction.symbolicHotKey

        var character: UInt16 = 0
        var keyCode: UInt16 = 0
        var modifiers: UInt32 = 0
        // 기본값: ⌃ + 화살표 (화살표 키 이벤트에는 fn 플래그가 붙는다)
        var flags: CGEventFlags = [.maskControl, .maskSecondaryFn]
        if CGSGetSymbolicHotKeyValue(hotKey, &character, &keyCode, &modifiers) == .success, keyCode != 0xFFFF {
            flags = CGEventFlags(rawValue: UInt64(modifiers))
        } else {
            Log.desktop.notice("symbolic hot key \(hotKey) unreadable; using default ⌃ arrow")
            keyCode = direction.fallbackKeyCode
        }

        // 꺼져 있으면 보내는 동안만 잠깐 켠다. 연달아 눌러도 마지막 입력 뒤에 한 번만 끄고,
        // 그사이 Unmouse 가 비정상 종료돼도 다음 실행 때 되돌린다 (SymbolicHotKeyGuard).
        SymbolicHotKeyGuard.shared.borrow(hotKey)

        // 사용자가 누르고 있는 Unmouse 단축키의 수정 키(⌘ 등)가 섞이지 않도록 플래그를 직접 지정한다.
        let source = CGEventSource(stateID: .privateState)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: keyDown) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
        return true
    }
}

/// 시스템 "왼쪽/오른쪽 Space 로 이동" 단축키를 잠깐 켰다가 원래대로 끄는 일을 맡는다.
///
/// - 연타: 이미 Unmouse 가 켜 둔 상태에서 다시 누르면 "원래 켜져 있던 것"으로 착각하지 않고, 끄는 시점만 뒤로 미룬다.
/// - 비정상 종료: 켜기 전에 "되돌릴 목록"을 설정에 적어 두고, 끈 뒤에 지운다. 끄기 전에 죽으면 다음 실행 때 끈다.
/// - 정상 종료: 앱이 끝날 때 남은 것을 바로 끈다.
@MainActor
final class SymbolicHotKeyGuard {
    static let shared = SymbolicHotKeyGuard()
    /// 되돌릴 단축키 번호를 적어 두는 설정 키
    nonisolated static let pendingKey = "symbolicHotKeysToRestore"
    /// 마지막 입력 뒤 이만큼 지나 WindowServer 가 이벤트를 처리했을 때 끈다
    nonisolated static let restoreDelay: TimeInterval = 0.3

    private let isEnabled: (Int32) -> Bool
    private let setEnabled: (Int32, Bool) -> Void
    private let loadPending: () -> [Int]
    private let storePending: ([Int]) -> Void
    private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    /// 지금 Unmouse 가 빌려 켜 둔 단축키
    private(set) var borrowed: Set<Int32> = []
    /// 예약된 끄기마다 붙는 번호. 더 늦게 예약된 것만 실제로 끈다.
    private var generation = 0

    init(isEnabled: @escaping (Int32) -> Bool = { CGSIsSymbolicHotKeyEnabled($0) },
         setEnabled: @escaping (Int32, Bool) -> Void = { _ = CGSSetSymbolicHotKeyEnabled($0, $1) },
         loadPending: @escaping () -> [Int] = { UserDefaults.standard.array(forKey: SymbolicHotKeyGuard.pendingKey) as? [Int] ?? [] },
         storePending: @escaping ([Int]) -> Void = { pending in
             if pending.isEmpty {
                 UserDefaults.standard.removeObject(forKey: SymbolicHotKeyGuard.pendingKey)
             } else {
                 UserDefaults.standard.set(pending, forKey: SymbolicHotKeyGuard.pendingKey)
             }
         },
         schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
         }) {
        self.isEnabled = isEnabled
        self.setEnabled = setEnabled
        self.loadPending = loadPending
        self.storePending = storePending
        self.schedule = schedule
    }

    /// 이벤트를 보내기 직전에 부른다. 사용자가 켜 둔 단축키는 건드리지 않는다.
    func borrow(_ hotKey: Int32) {
        if !borrowed.contains(hotKey) {
            guard !isEnabled(hotKey) else { return }
            Log.desktop.info("symbolic hot key \(hotKey) disabled in System Settings; enabling briefly")
            borrowed.insert(hotKey)
            savePending()
            setEnabled(hotKey, true)
        }
        generation += 1
        let mine = generation
        schedule(Self.restoreDelay) { [weak self] in
            guard let self, self.generation == mine else { return } // 그사이 또 눌렀다: 그 예약이 끈다
            self.restoreAll()
        }
    }

    /// 빌려 켠 것을 모두 끈다 (예약된 시점·앱 종료 때).
    func restoreAll() {
        guard !borrowed.isEmpty else { return }
        for hotKey in borrowed { setEnabled(hotKey, false) }
        borrowed = []
        savePending()
    }

    /// 실행할 때: 지난번에 끄지 못하고 끝났으면 지금 끈다.
    func recoverAfterUnexpectedExit() {
        let pending = loadPending()
        guard !pending.isEmpty else { return }
        Log.desktop.notice("restoring \(pending.count) symbolic hot keys left enabled by a previous run")
        for hotKey in pending { setEnabled(Int32(hotKey), false) }
        storePending([])
    }

    private func savePending() {
        storePending(borrowed.sorted().map(Int.init))
    }
}
