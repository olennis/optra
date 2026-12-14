import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Unmouse

// 순수 로직만 검증한다. 비공개 API·권한·실제 키보드 배열 조회·전역 단축키 등록은 다루지 않는다.

private func window(_ id: CGWindowID, _ frame: CGRect, _ location: WindowInfo.Location = .visible, rank: Int = 0) -> WindowInfo {
    WindowInfo(id: id, pid: 1, appName: "App", title: "", icon: nil, frame: frame, location: location, ax: nil, rank: rank)
}

private func shortcut(_ key: Int, _ modifiers: Int) -> Shortcut {
    Shortcut(keyCode: UInt32(key), carbonModifiers: UInt32(modifiers))
}

// MARK: - 힌트 글자

@Suite struct HintLabelTests {
    @Test func emptyForZero() {
        #expect(HintScanner.labels(count: 0).isEmpty)
    }

    @Test func singleLettersUpTo26() {
        let labels = HintScanner.labels(count: 26)
        #expect(labels.count == 26)
        #expect(labels.allSatisfy { $0.count == 1 })
        #expect(Set(labels).count == 26)
        #expect(labels.first == "A") // 홈 로우부터
    }

    @Test(arguments: [27, 100, 676, 677])
    func uniqueSameLengthAndPrefixFree(count: Int) {
        let labels = HintScanner.labels(count: count)
        #expect(labels.count == count)
        #expect(Set(labels).count == count)
        let length = labels[0].count
        #expect(labels.allSatisfy { $0.count == length })
        #expect(length == (count <= 26 ? 1 : count <= 676 ? 2 : 3))
    }
}

// MARK: - Mission Control 배치

@Suite struct MissionLayoutTests {
    let rect = CGRect(x: 64, y: 118, width: 1600, height: 900)

    @Test func emptyInput() {
        #expect(MissionLayout.compute([], in: rect).frames.isEmpty)
    }

    @Test func placesEveryWindowInsideWithoutOverlap() {
        let windows = [
            window(1, CGRect(x: 0, y: 0, width: 1200, height: 800)),
            window(2, CGRect(x: 600, y: 300, width: 800, height: 600)),
            window(3, CGRect(x: 100, y: 500, width: 500, height: 400)),
            window(4, CGRect(x: 0, y: 0, width: 900, height: 600), .otherSpace("Desktop 2"), rank: 1_000_000),
            window(5, CGRect(x: 0, y: 0, width: 300, height: 200), .minimized, rank: 3_000_000),
        ]
        let layout = MissionLayout.compute(windows, in: rect)
        #expect(Set(layout.order) == Set(windows.map(\.id)))
        let frames = Array(layout.frames.values)
        for frame in frames {
            #expect(rect.insetBy(dx: -1, dy: -1).contains(frame))
        }
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] {
                #expect(a.intersection(b).width < 1 || a.intersection(b).height < 1)
            }
        }
    }

    @Test func keepsAspectRatio() {
        let w = window(1, CGRect(x: 0, y: 0, width: 1600, height: 900))
        let frame = MissionLayout.compute([w], in: rect).frames[1]!
        #expect(abs(frame.width / frame.height - 1600.0 / 900.0) < 0.02)
    }
}

// MARK: - 데스크탑·디스플레이

@Suite struct SpaceAndDisplayTests {
    let map: SpaceMap = {
        var map = SpaceMap()
        map.displaySpaces = [[1, 2, 3], [10, 11]]
        return map
    }()

    @Test func neighborsOnTheSameDisplay() {
        #expect(map.neighbor(of: 2, by: 1) == 3)
        #expect(map.neighbor(of: 2, by: -1) == 1)
        #expect(map.neighbor(of: 10, by: 1) == 11)
    }

    @Test func edgesAndUnknownSpacesHaveNoNeighbor() {
        #expect(map.neighbor(of: 3, by: 1) == nil)
        #expect(map.neighbor(of: 1, by: -1) == nil)
        #expect(map.neighbor(of: 11, by: 1) == nil) // 다른 디스플레이로 넘어가지 않는다
        #expect(map.neighbor(of: 99, by: 1) == nil)
    }

    @Test func windowBelongsToDisplayWithMostOverlapOrNearest() {
        let left = SwitcherDisplay(id: 1, name: "L", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2)
        let right = SwitcherDisplay(id: 2, name: "R", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), scale: 2)
        #expect(SwitcherDisplay.owner(of: CGRect(x: 800, y: 100, width: 600, height: 400), among: [left, right]) == right)
        #expect(SwitcherDisplay.owner(of: CGRect(x: 2500, y: 100, width: 300, height: 300), among: [left, right]) == right)
        #expect(SwitcherDisplay.owner(of: CGRect(x: -900, y: 100, width: 300, height: 300), among: [left, right]) == left)
    }
}

// MARK: - 기능 켜기/끄기와 기본값

/// 인자 도메인은 프로세스 전체가 같이 쓰므로 이 묶음은 차례로 돌리고 원래대로 되돌린다.
@Suite(.serialized) struct FeatureTests {
    /// 디스크에 아무것도 쓰지 않는 테스트용 설정. "이미 저장된 값"은 휘발성 인자 도메인으로 흉내 낸다.
    private func withDefaults(saved: [String: Any] = [:], _ body: (UserDefaults) -> Void) {
        let defaults = UserDefaults(suiteName: "UnmouseTests.\(UUID().uuidString)")!
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(original.merging(saved) { _, new in new }, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        body(defaults)
    }

    @Test func allFeaturesDefaultOnWithoutWritingPreferences() {
        withDefaults { defaults in
            Preferences.registerDefaults(defaults)
            #expect(Feature.enabled(in: defaults) == Set(Feature.allCases))
            // 기본값은 등록 도메인에만 있고, 사용자가 바꾼 값(인자·영구 도메인)으로 쓰이지 않는다
            let argument = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            #expect(Feature.allCases.allSatisfy { argument[$0.defaultsKey] == nil })
            #expect(defaults.volatileDomain(forName: UserDefaults.registrationDomain)[Feature.hints.defaultsKey] as? Bool == true)
        }
    }

    @Test func existingSettingsSurviveRegistration() {
        withDefaults(saved: [Preferences.includeOtherSpaces: true, Feature.hints.defaultsKey: false]) { defaults in
            Preferences.registerDefaults(defaults)
            #expect(defaults.bool(forKey: Preferences.includeOtherSpaces))
            #expect(Feature.enabled(in: defaults) == [.switcher, .scroll])
        }
    }

    @Test func shortcutStorageKeysAreUnchanged() {
        // 이전 버전에서 저장한 단축키를 그대로 읽어야 한다
        #expect(HotKeySlot.allCases.map(\.defaultsKey) ==
                ["shortcut", "hintShortcut", "scrollShortcut", "nextDisplayShortcut", "previousDesktopShortcut", "nextDesktopShortcut"])
        #expect(Feature.allCases.map(\.defaultsKey) == ["featureEnabled.switcher", "featureEnabled.hints", "featureEnabled.scroll"])
    }

    @Test func disabledFeaturesReleaseTheirShortcuts() {
        #expect(FeaturePolicy.activeSlots(enabled: Set(Feature.allCases)) == HotKeySlot.allCases)
        // 선택기를 끄면 다음 디스플레이 단축키도 함께 꺼진다. 데스크탑 이동은 항상 켜져 있다.
        #expect(FeaturePolicy.activeSlots(enabled: [.hints, .scroll]) == [.hints, .scroll, .previousDesktop, .nextDesktop])
        #expect(FeaturePolicy.activeSlots(enabled: []) == [.previousDesktop, .nextDesktop])
    }

    @Test func accessibilityPromptOnlyWhenAFeatureNeedsIt() {
        #expect(!FeaturePolicy.shouldPromptForAccessibility(trusted: true, enabled: Set(Feature.allCases)))
        #expect(FeaturePolicy.shouldPromptForAccessibility(trusted: false, enabled: [.hints]))
        #expect(FeaturePolicy.shouldPromptForAccessibility(trusted: false, enabled: [.scroll]))
        #expect(!FeaturePolicy.shouldPromptForAccessibility(trusted: false, enabled: [.switcher]))
        #expect(!FeaturePolicy.shouldPromptForAccessibility(trusted: false, enabled: []))
    }

    @Test func duplicatesAreCheckedOnlyAmongEnabledFeatures() {
        let optionF = shortcut(kVK_ANSI_F, optionKey)
        var shortcuts = Dictionary(uniqueKeysWithValues: HotKeySlot.allCases.map { ($0, $0.defaultShortcut) })
        let all = Set(HotKeySlot.allCases)
        #expect(FeaturePolicy.duplicate(of: optionF, for: .scroll, in: shortcuts, active: all) == .hints)
        let hintsOff = all.subtracting([.hints])
        #expect(FeaturePolicy.duplicate(of: optionF, for: .scroll, in: shortcuts, active: hintsOff) == nil)
        shortcuts[.scroll] = optionF
        #expect(FeaturePolicy.duplicate(of: optionF, for: .scroll, in: shortcuts, active: all) == .hints) // 자기 자신은 제외
    }
}

// MARK: - ⌥ 단축키 충돌 판정

@Suite struct ShortcutConflictTests {
    let optionL = shortcut(kVK_ANSI_L, optionKey)
    let optionF = shortcut(kVK_ANSI_F, optionKey)
    let us = "com.apple.keylayout.US"
    let german = "com.apple.keylayout.German"

    @Test func essentialCharactersWarnOnAnyLayout() {
        #expect(ShortcutConflict.judge(optionL, produced: "@", isDeadKey: false, layoutID: german) == .character("@"))
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_N, optionKey), produced: "~", isDeadKey: false, layoutID: us) == .character("~"))
    }

    @Test func usLayoutSymbolsAreNotWarned() {
        // US 배열의 ⌥F = ƒ 는 거의 쓰지 않으므로 행에서 경고하지 않는다 (탭 푸터 한 줄로만 안내)
        #expect(ShortcutConflict.judge(optionF, produced: "ƒ", isDeadKey: false, layoutID: us) == nil)
        #expect(ShortcutConflict.judge(optionF, produced: "ƒ", isDeadKey: false, layoutID: "com.apple.keylayout.ABC") == nil)
    }

    @Test func otherLayoutsWarnForAnyCharacter() {
        #expect(ShortcutConflict.judge(optionF, produced: "ƒ", isDeadKey: false, layoutID: german) == .character("ƒ"))
        #expect(ShortcutConflict.judge(optionF, produced: "ƒ", isDeadKey: false, layoutID: nil) == .character("ƒ"))
    }

    @Test func deadKeysWarnOnAnyLayout() {
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_E, optionKey), produced: "", isDeadKey: true, layoutID: us) == .deadKey)
    }

    @Test func onlyOptionWithoutCommandOrControl() {
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_L, optionKey | cmdKey), produced: "@", isDeadKey: false, layoutID: german) == nil)
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_L, optionKey | controlKey), produced: "@", isDeadKey: false, layoutID: german) == nil)
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_L, cmdKey), produced: "@", isDeadKey: false, layoutID: german) == nil)
        // ⌥⇧ 는 대상이다
        #expect(ShortcutConflict.judge(shortcut(kVK_ANSI_L, optionKey | shiftKey), produced: "|", isDeadKey: false, layoutID: us) == .character("|"))
    }

    @Test func nothingTypedMeansNoConflict() {
        #expect(ShortcutConflict.judge(optionF, produced: "", isDeadKey: false, layoutID: german) == nil)
        #expect(ShortcutConflict.judge(optionF, produced: nil, isDeadKey: false, layoutID: german) == nil)
        #expect(ShortcutConflict.judge(shortcut(kVK_Tab, optionKey), produced: "\t", isDeadKey: false, layoutID: german) == nil)
    }
}

// MARK: - 백그라운드 캡처 범위

@Suite struct CapturePolicyTests {
    @Test func prewarmOnlyWindowsVisibleOnTheCurrentDesktop() {
        let windows = [
            window(1, .zero, .visible), window(2, .zero, .otherSpace("Desktop 2")),
            window(3, .zero, .minimized), window(4, .zero, .hidden), window(5, .zero, .visible),
        ]
        #expect(CapturePolicy.prewarmTargets(windows).map(\.id) == [1, 5])
    }

    @Test func keepsOldPreviewsOfOtherDesktopsButDropsClosedWindows() {
        // 2(다른 데스크탑)는 이번에 찍지 않아도 남기고, 9(닫힌 창)만 지운다
        let kept = CapturePolicy.keptThumbnails(existing: [1, 2, 9], alive: [1, 2, 3])
        #expect(kept == [1, 2])
    }
}

// MARK: - 수집 단일 실행

@Suite struct SingleFlightTests {
    final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var running = 0
        private(set) var maxRunning = 0
        private(set) var runs = 0
        func enter() { lock.lock(); running += 1; runs += 1; maxRunning = max(maxRunning, running); lock.unlock() }
        func leave() { lock.lock(); running -= 1; lock.unlock() }
    }

    @Test func runsOneAtATimeAndSharesNewerResults() {
        let flight = SingleFlight<Int>()
        let probe = Probe()
        let results = NSMutableArray()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let value = flight.run {
                probe.enter()
                usleep(50_000)
                probe.leave()
                return probe.runs
            }
            objc_sync_enter(results); results.add(value); objc_sync_exit(results)
        }
        #expect(probe.maxRunning == 1)
        // 동시에 들어온 요청은 첫 실행 뒤 한 번 더 돈 결과를 함께 쓴다
        #expect(probe.runs <= 2)
        #expect(results.count == 8)
    }

    @Test func laterRequestsGetFreshResults() {
        let flight = SingleFlight<Int>()
        var counter = 0
        let first = flight.run { counter += 1; return counter }
        let second = flight.run { counter += 1; return counter }
        #expect(first == 1)
        #expect(second == 2) // 앞선 결과를 재사용하지 않는다 (요청 뒤에 시작된 결과가 아니므로)
    }
}

// MARK: - 스크롤 모드 끝낼 때 포인터 복귀

@Suite struct PointerRestoreTests {
    let screens = [CGRect(x: 0, y: 0, width: 1728, height: 1117)]
    let original = CGPoint(x: 100, y: 200)
    let warped = CGPoint(x: 800, y: 500)

    @Test func returnsToOriginalWhenPointerStayedPut() {
        #expect(PointerRestore.destination(original: original, warpedTo: warped, current: warped, screens: screens) == original)
        #expect(PointerRestore.destination(original: original, warpedTo: warped, current: CGPoint(x: 801, y: 501), screens: screens) == original)
    }

    @Test func staysWhenUserMovedTheMouse() {
        #expect(PointerRestore.destination(original: original, warpedTo: warped, current: CGPoint(x: 900, y: 500), screens: screens) == nil)
    }

    @Test func staysWhenOriginalIsOffScreen() {
        // 그사이 디스플레이를 뺐을 때
        #expect(PointerRestore.destination(original: CGPoint(x: 3000, y: 200), warpedTo: warped, current: warped, screens: screens) == nil)
    }

    @Test func staysWhenNothingWasRecorded() {
        #expect(PointerRestore.destination(original: nil, warpedTo: warped, current: warped, screens: screens) == nil)
        #expect(PointerRestore.destination(original: original, warpedTo: nil, current: warped, screens: screens) == nil)
    }
}
