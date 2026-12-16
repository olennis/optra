import AppKit
import Carbon.HIToolbox
import os

// 시스템 상태에 기대지 않는 판단 로직. 단위 테스트(Tests/OptraTests)로 검증한다.

// MARK: - 기능별 켜기/끄기

/// 설정에서 켜고 끌 수 있는 기능. 데스크탑 이동 단축키는 끄지 않는다.
enum Feature: String, CaseIterable {
    case switcher, hints, scroll

    /// UserDefaults 키. 기본값(켜짐)은 registerDefaults 로만 등록하고 실행할 때 직접 써 넣지 않는다.
    var defaultsKey: String { "featureEnabled.\(rawValue)" }

    /// 이 기능을 끄면 함께 해제되는 단축키
    var slots: [HotKeySlot] {
        switch self {
        case .switcher: [.switcher, .nextDisplay]
        case .hints: [.hints]
        case .scroll: [.scroll]
        }
    }

    /// 손쉬운 사용 권한이 없으면 아예 동작하지 않는 기능 (선택기는 권한 없이도 지금 화면의 창은 보여 준다)
    var requiresAccessibility: Bool { self != .switcher }

    var title: String {
        switch self {
        case .switcher: L10n.text("Window Switcher")
        case .hints: L10n.text("Click Hints")
        case .scroll: L10n.text("Keyboard Scroll")
        }
    }

    /// 토스트처럼 좁은 곳에 단축키와 함께 쓰는 짧은 이름 ("⌥Tab 창 전환")
    var shortTitle: String {
        switch self {
        case .switcher: L10n.text("windows")
        case .hints: L10n.text("click")
        case .scroll: L10n.text("scroll")
        }
    }

    /// 기능 소개에 쓰는 SF Symbol
    var symbol: String {
        switch self {
        case .switcher: "rectangle.3.group"
        case .hints: "cursorarrow.click.2"
        case .scroll: "scroll"
        }
    }

    func isEnabled(in defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: defaultsKey) }

    static var registrationDefaults: [String: Any] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.defaultsKey, true) })
    }

    static func enabled(in defaults: UserDefaults = .standard) -> Set<Feature> {
        Set(allCases.filter { $0.isEnabled(in: defaults) })
    }
}

extension HotKeySlot {
    /// 이 단축키를 켜고 끄는 기능. 데스크탑 이동은 nil (항상 켜짐).
    var feature: Feature? {
        switch self {
        case .switcher, .nextDisplay: .switcher
        case .hints: .hints
        case .scroll: .scroll
        case .previousDesktop, .nextDesktop: nil
        }
    }
}

enum FeaturePolicy {
    /// 지금 등록해야 하는 단축키: 꺼진 기능의 단축키는 건너뛴다 (다른 앱이 쓸 수 있도록).
    static func activeSlots(enabled: Set<Feature>) -> [HotKeySlot] {
        HotKeySlot.allCases.filter { slot in slot.feature.map(enabled.contains) ?? true }
    }

    /// 실행할 때 권한 때문에 설정 창을 띄울지: 권한이 없어 아예 동작하지 않는 기능이 하나라도 켜져 있을 때만.
    /// 데스크탑 이동은 누르는 순간 이유와 함께 설정을 연다.
    static func shouldPromptForAccessibility(trusted: Bool, enabled: Set<Feature>) -> Bool {
        !trusted && enabled.contains { $0.requiresAccessibility }
    }

    /// 켜진 기능끼리만 겹치는지 본다. 겹치는 다른 단축키 자리를 돌려준다.
    static func duplicate(of candidate: Shortcut, for slot: HotKeySlot,
                          in shortcuts: [HotKeySlot: Shortcut], active: Set<HotKeySlot>) -> HotKeySlot? {
        shortcuts.first { $0.key != slot && active.contains($0.key) && $0.value == candidate }?.key
    }
}

// MARK: - ⌥ 단축키와 문자 입력 충돌

enum ShortcutConflict: Equatable {
    /// 이 배열에서 그 조합이 문자를 입력한다
    case character(String)
    /// 악센트 등을 붙이는 데드 키다
    case deadKey

    /// 배열과 관계없이 늘 경고하는 문자 (코드·메일 주소에 자주 쓰여, 다른 배열에서 ⌥ 로 입력하는 경우가 많다)
    static let essentialCharacters: Set<String> = ["@", "\\", "|", "{", "}", "[", "]", "~", "€"]
    /// 경고를 줄이기 위해 "흔한 기본 배열"로 보는 것. 이 배열에서는 위 문자·데드 키만 경고한다.
    static let usLikeLayouts: Set<String> = ["com.apple.keylayout.US", "com.apple.keylayout.ABC"]

    /// 판정만 한다 (키보드 배열 조회는 하지 않음). ⌘·⌃ 없이 ⌥ 를 쓰는 조합만 대상이다.
    static func judge(_ shortcut: Shortcut, produced: String?, isDeadKey: Bool, layoutID: String?) -> ShortcutConflict? {
        let mods = shortcut.carbonModifiers
        guard mods & UInt32(optionKey) != 0, mods & UInt32(cmdKey) == 0, mods & UInt32(controlKey) == 0 else { return nil }
        if isDeadKey { return .deadKey }
        guard let produced, !produced.isEmpty,
              produced.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) })
        else { return nil }
        if essentialCharacters.contains(produced) { return .character(produced) }
        if let layoutID, usLikeLayouts.contains(layoutID) { return nil }
        return .character(produced)
    }

    /// 지금 키보드 배열(한글 입력 중이면 함께 쓰는 영문 배열)에서 판정한다.
    static func check(_ shortcut: Shortcut) -> ShortcutConflict? {
        let mods = shortcut.carbonModifiers
        guard mods & UInt32(optionKey) != 0, mods & UInt32(cmdKey) == 0, mods & UInt32(controlKey) == 0,
              let typed = KeyNames.typed(keyCode: shortcut.keyCode, carbonModifiers: mods) else { return nil }
        return judge(shortcut, produced: typed.text, isDeadKey: typed.isDeadKey, layoutID: typed.layoutID)
    }

    func message(for shortcut: Shortcut) -> String {
        switch self {
        case .character(let text):
            L10n.format("In this keyboard layout, %@ types “%@”. To type that character, choose a different shortcut.", shortcut.display, text)
        case .deadKey:
            L10n.format("In this keyboard layout, %@ is used to type accented characters. To type them, choose a different shortcut.", shortcut.display)
        }
    }
}

// MARK: - 백그라운드 캡처 범위

enum CapturePolicy {
    /// 선택기가 닫혀 있을 때 미리 찍을 창: 지금 데스크탑(Space)에서 화면에 보이는 창만.
    /// 다른 데스크탑·최소화·가려진 창은 상시로 찍지 않는다 (마지막으로 본 모습이나 앱 아이콘으로 보인다).
    static func prewarmTargets(_ windows: [WindowInfo]) -> [WindowInfo] {
        windows.filter { $0.location == .visible }
    }

    /// 미리 찍어 둔 썸네일 중 남길 것: 닫힌 창만 지운다. 다른 데스크탑 창의 예전 모습은 아이콘보다 나으므로 남긴다.
    static func keptThumbnails(existing: Set<CGWindowID>, alive: Set<CGWindowID>) -> Set<CGWindowID> {
        existing.intersection(alive)
    }
}

// MARK: - 수집 단일 실행

/// 한 번에 하나만 실행한다. 기다리는 동안 내 요청 이후에 시작된 실행이 끝났으면 그 결과를 그대로 쓴다.
/// 실행이 직렬이므로 먼저 시작한(오래된) 결과가 나중 결과를 덮어쓰지 않는다.
final class SingleFlight<Value>: @unchecked Sendable {
    private let gate = NSLock()
    private var latest: (startedAt: UInt64, value: Value)?
    private let now: () -> UInt64

    init(now: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.now = now
    }

    func run(_ work: () -> Value) -> Value {
        let requested = now()
        gate.lock()
        defer { gate.unlock() }
        if let latest, latest.startedAt >= requested { return latest.value }
        let started = now()
        let value = work()
        latest = (started, value)
        return value
    }
}

// MARK: - 스크롤 모드를 끝낼 때 포인터 복귀

enum PointerRestore {
    /// 돌려놓을 자리. 스크롤 모드 중 사용자가 마우스를 직접 움직였거나(옮겨 둔 자리에서 벗어남),
    /// 원래 자리가 지금 연결된 화면 밖이면 nil.
    static func destination(original: CGPoint?, warpedTo: CGPoint?, current: CGPoint?,
                            screens: [CGRect], tolerance: CGFloat = 2) -> CGPoint? {
        guard let original, let warpedTo, let current,
              hypot(current.x - warpedTo.x, current.y - warpedTo.y) <= tolerance,
              screens.contains(where: { $0.contains(original) }) else { return nil }
        return original
    }
}

// MARK: - 버전

/// 버전은 Resources/Info.plist 한 곳에서 관리한다 (CFBundleShortVersionString = 표시 버전, CFBundleVersion = 빌드 번호).
/// 규칙은 README 의 Versioning 절 참고 (SemVer).
enum AppVersion {
    /// "1.0 (1)". 앱 번들이 아닌 개발용 실행(swift run 등)에는 Info.plist 가 없어 nil.
    static func display(info: [String: Any]?) -> String? {
        guard let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty else { return nil }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    static var current: String? { display(info: Bundle.main.infoDictionary) }

    /// 표시 버전 형식: MAJOR.MINOR 또는 MAJOR.MINOR.PATCH (1.0 은 1.0.0 과 같다)
    static func isValidMarketingVersion(_ value: String) -> Bool {
        value.range(of: #"^(0|[1-9]\d*)\.(0|[1-9]\d*)(\.(0|[1-9]\d*))?$"#, options: .regularExpression) != nil
    }
}

// MARK: - 옛 이름(Unmouse)에서 설정 이어받기

/// 앱 이름이 Unmouse → Optra 로, 번들 ID 가 app.unmouse.Unmouse → dev.dh.optra 로 바뀌었다.
/// 설정(UserDefaults)은 번들 ID 별로 저장되므로 첫 실행 때 옛 도메인의 값을 한 번 복사한다.
/// 이미 새 도메인에 있는 값은 덮어쓰지 않는다. 권한(손쉬운 사용·화면 녹화)은 옮길 수 없어 다시 허용해야 한다.
enum LegacyDefaultsMigration {
    static let legacyDomain = "app.unmouse.Unmouse"
    static let bundleIdentifier = "dev.dh.optra"
    static let doneKey = "migratedFromLegacyDomain"

    /// 새 도메인에 써야 할 값. 이미 마쳤으면 빈 값.
    static func valuesToCopy(legacy: [String: Any]?, current: [String: Any]) -> [String: Any] {
        guard current[doneKey] == nil, let legacy else { return [:] }
        return legacy.filter { key, _ in current[key] == nil && key != doneKey }
    }

    /// 앱 시작 직후, 기본값 등록과 설정 읽기보다 먼저 부른다. 배포 번들(dev.dh.optra)에서만 동작한다.
    static func runAtLaunch(bundleIdentifier: String? = Bundle.main.bundleIdentifier, defaults: UserDefaults = .standard) {
        guard bundleIdentifier == Self.bundleIdentifier else { return }
        let current = defaults.persistentDomain(forName: Self.bundleIdentifier) ?? [:]
        guard current[doneKey] == nil else { return }
        let values = valuesToCopy(legacy: defaults.persistentDomain(forName: legacyDomain), current: current)
        for (key, value) in values { defaults.set(value, forKey: key) }
        defaults.set(true, forKey: doneKey)
        Log.app.info("legacy settings migrated count=\(values.count, privacy: .public)")
    }
}

// MARK: - 로그

/// `log stream --predicate 'subsystem == "dev.dh.optra"'` 로 본다.
/// 창 제목·앱 내용·입력한 키는 기록하지 않는다 (개수·소요 시간·결과 코드만).
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "dev.dh.optra"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let catalog = Logger(subsystem: subsystem, category: "catalog")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let focus = Logger(subsystem: subsystem, category: "focus")
    static let desktop = Logger(subsystem: subsystem, category: "desktop")
    static let scan = Logger(subsystem: subsystem, category: "scan")
    static let gesture = Logger(subsystem: subsystem, category: "gesture")

    static func milliseconds(since start: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }
}
