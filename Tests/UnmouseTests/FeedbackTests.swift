import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Unmouse

// 토스트 판정, 메뉴 막대 경고, 첫 실행 안내, 버전, 안정화(시스템 단축키·Chromium 속성 원복).
// 실제 설정·권한·시스템 단축키는 건드리지 않는다 (모두 가짜 저장소·가짜 함수로 확인).

// MARK: - 토스트

@Suite struct ToastPolicyTests {
    @Test func durationsByLevel() {
        #expect(ToastMessage(text: "a").duration == 1.6)
        #expect(ToastMessage(text: "a", level: .warning).duration == 2.5)
        #expect(ToastMessage(text: "a", customDuration: 4).duration == 4)
        #expect(ToastMessage(text: "a", spinner: true).duration == ToastPolicy.maxPersistent)
    }

    @Test func catalogueIsInformationalWithAgreedDurations() {
        #expect(ToastMessage.noClickable.duration == 1.5)
        #expect(ToastMessage.noScrollWindow.duration == 1.5)
        #expect(ToastMessage.closeSwitcherFirst.duration == 2)
        #expect(ToastMessage.scanning.spinner)
        let ready = ToastMessage.ready([(.switcher, Feature.switcher.slots[0].defaultShortcut)])
        #expect(ready.duration == 4)
        #expect(ready.text.contains(HotKeySlot.switcher.defaultShortcut.display)) // 실제 설정 키
        for message in [ToastMessage.scanning, .noClickable, .noScrollWindow, .closeSwitcherFirst, ready] {
            #expect(message.level == .info) // 정보 수준만 (시끄럽지 않게)
        }
    }

    @Test func oneAtATimeSameMessageExtends() {
        #expect(ToastPolicy.action(current: nil, incoming: .noClickable) == .replace)
        #expect(ToastPolicy.action(current: .noClickable, incoming: .noClickable) == .extend)
        #expect(ToastPolicy.action(current: .scanning, incoming: .noClickable) == .replace)
    }

    @Test func bottomCenterEightyPointsUpCappedWidth() {
        let visible = CGRect(x: 0, y: 70, width: 1728, height: 1000)
        let frame = ToastPolicy.frame(contentWidth: 300, in: visible)
        #expect(frame == CGRect(x: 714, y: 150, width: 300, height: 40))
        #expect(ToastPolicy.frame(contentWidth: 900, in: visible).width == 420)
        // 두 번째 화면처럼 원점이 다른 영역에서도 그 화면 가운데
        let second = CGRect(x: 1728, y: 0, width: 1000, height: 800)
        #expect(ToastPolicy.frame(contentWidth: 200, in: second).midX == second.midX)
    }

    @Test func announcementPriority() {
        #expect(ToastPolicy.announcementPriority(.info) == .medium)
        #expect(ToastPolicy.announcementPriority(.warning) == .high)
    }
}

// MARK: - 메뉴 막대 경고

@Suite struct StatusAlertTests {
    let all = Set(Feature.allCases)

    @Test func noAlertWhenEverythingWorks() {
        #expect(StatusAlert.current(trusted: true, enabled: all, unregistered: []) == nil)
    }

    @Test func permissionOnlyForFeaturesThatNeedIt() {
        #expect(StatusAlert.current(trusted: false, enabled: all, unregistered: []) == .accessibility)
        #expect(StatusAlert.current(trusted: false, enabled: [.switcher], unregistered: []) == nil)
        // 권한 문제가 단축키 문제보다 먼저
        #expect(StatusAlert.current(trusted: false, enabled: all, unregistered: [.hints]) == .accessibility)
    }

    @Test func unregisteredShortcutsOfEnabledFeaturesOnly() {
        #expect(StatusAlert.current(trusted: true, enabled: all, unregistered: [.hints]) == .shortcuts)
        #expect(StatusAlert.current(trusted: true, enabled: [.switcher, .scroll], unregistered: [.hints]) == nil)
        #expect(StatusAlert.current(trusted: true, enabled: all, unregistered: [.nextDesktop]) == nil)
    }

    @Test func alertPointsToTheRightTabAndDescribesTheIcon() {
        #expect(StatusAlert.accessibility.settingsTab == .permissions)
        #expect(StatusAlert.shortcuts.settingsTab == .shortcuts)
        #expect(StatusAlert.accessibility.iconDescription == L10n.text("Unmouse – Permission needed"))
    }
}

// MARK: - 첫 실행 안내

@Suite struct OnboardingPolicyTests {
    @Test func newUsersGetAToastOrTheWindow() {
        #expect(OnboardingPolicy.decide(saved: [:], trusted: true) == .toast)
        #expect(OnboardingPolicy.decide(saved: [:], trusted: false) == .window)
    }

    @Test func seenOnceNeverAgain() {
        #expect(OnboardingPolicy.decide(saved: [Preferences.onboardingSeen: true], trusted: false) == .none)
    }

    @Test(arguments: ["lastLaunchStatus", "shortcut", "hintShortcut", "featureEnabled.hints", Preferences.includeOtherSpaces,
                      "NSStatusItem Preferred Position Item-0"])
    func existingUsersAreOnlyMarked(key: String) {
        #expect(OnboardingPolicy.decide(saved: [key: "x"], trusted: false) == .markOnly)
        #expect(OnboardingPolicy.decide(saved: [key: "x", Preferences.onboardingSeen: false], trusted: true) == .markOnly)
    }

    /// 로그인 시 자동 실행은 사용자가 직접 체크해야 한다 (기본 꺼짐)
    @MainActor @Test func launchAtLoginIsOffByDefault() {
        #expect(OnboardingModel(shortcuts: [:], enabled: []).launchAtLogin == false)
    }

    @Test func unrelatedKeysDoNotCount() {
        #expect(OnboardingPolicy.decide(saved: ["SomethingElse": 1], trusted: false) == .window)
    }
}

// MARK: - 버전

@Suite struct VersionTests {
    @Test func display() {
        #expect(AppVersion.display(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]) == "1.0 (1)")
        #expect(AppVersion.display(info: ["CFBundleShortVersionString": "1.2.3"]) == "1.2.3")
        #expect(AppVersion.display(info: nil) == nil)
    }

    @Test func semVerShapes() {
        for good in ["1.0", "1.0.0", "1.10.2", "0.9"] { #expect(AppVersion.isValidMarketingVersion(good)) }
        for bad in ["1", "v1.0", "1.0-beta", "01.0", "1.0.0.0", ""] { #expect(!AppVersion.isValidMarketingVersion(bad)) }
    }

    /// 버전은 Resources/Info.plist 한 곳에만 있고, 그 값이 규칙에 맞는다. 현재 표기(1.0)는 바꾸지 않는다.
    @Test func infoPlistIsTheSingleSource() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(version == "1.0")
        #expect(AppVersion.isValidMarketingVersion(version))
        #expect(Int(info["CFBundleVersion"] as? String ?? "") != nil)
        let changelog = try String(contentsOf: root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        #expect(changelog.contains("\n## Unreleased"))
    }
}

// MARK: - 안정화

@MainActor
@Suite struct SymbolicHotKeyGuardTests {
    /// 가짜 시스템 단축키 상태·저장소·타이머
    final class Fake {
        var enabled: [Int32: Bool] = [:]
        var sets: [(Int32, Bool)] = []
        var pending: [Int] = []
        var scheduled: [@MainActor () -> Void] = []

        @MainActor func guardian() -> SymbolicHotKeyGuard {
            SymbolicHotKeyGuard(isEnabled: { self.enabled[$0] ?? false },
                                setEnabled: { self.enabled[$0] = $1; self.sets.append(($0, $1)) },
                                loadPending: { self.pending }, storePending: { self.pending = $0 },
                                schedule: { _, work in self.scheduled.append(work) })
        }
    }

    @Test func leavesUserEnabledShortcutAlone() {
        let fake = Fake()
        fake.enabled[79] = true
        let guardian = fake.guardian()
        guardian.borrow(79)
        fake.scheduled.forEach { $0() }
        #expect(fake.sets.isEmpty)
        #expect(fake.enabled[79] == true)
    }

    @Test func enablesBrieflyAndRecordsUntilRestored() {
        let fake = Fake()
        let guardian = fake.guardian()
        guardian.borrow(81)
        #expect(fake.enabled[81] == true)
        #expect(fake.pending == [81]) // 비정상 종료 대비 기록
        fake.scheduled.forEach { $0() }
        #expect(fake.enabled[81] == false)
        #expect(fake.pending.isEmpty)
    }

    @Test func rapidPressesRestoreOnceAfterTheLast() {
        let fake = Fake()
        let guardian = fake.guardian()
        guardian.borrow(79)
        guardian.borrow(79) // 이미 켜 둔 것을 "원래 켜져 있던 것"으로 착각하지 않는다
        guardian.borrow(81)
        #expect(fake.sets.filter { $0.1 }.count == 2)
        fake.scheduled[0]() // 앞선 예약: 그사이 또 눌렀으므로 아무것도 하지 않는다
        #expect(fake.enabled[79] == true)
        fake.scheduled.last!()
        #expect(fake.enabled[79] == false && fake.enabled[81] == false)
        #expect(fake.pending.isEmpty)
    }

    @Test func recoversAfterUnexpectedExit() {
        let fake = Fake()
        fake.pending = [79, 81]
        fake.enabled = [79: true, 81: true]
        fake.guardian().recoverAfterUnexpectedExit()
        #expect(fake.enabled[79] == false && fake.enabled[81] == false)
        #expect(fake.pending.isEmpty)
    }

    @Test func restoreAllOnQuit() {
        let fake = Fake()
        let guardian = fake.guardian()
        guardian.borrow(79)
        guardian.restoreAll()
        #expect(fake.enabled[79] == false)
        #expect(fake.pending.isEmpty)
    }
}

@Suite struct TemporaryOverrideTests {
    @Test func restoresOnlyWhatItTurnedOn() {
        var writes: [Bool] = []
        #expect(TemporaryOverride.enable(read: { true }, write: { writes.append($0) }) == nil)
        #expect(writes.isEmpty) // 원래 켜져 있었으면 손대지 않는다

        let override = TemporaryOverride.enable(read: { false }, write: { writes.append($0) })
        #expect(writes == [true])
        override?.restore()
        #expect(writes == [true, false])

        writes = []
        TemporaryOverride.enable(read: { nil }, write: { writes.append($0) })?.restore() // 읽을 수 없으면 꺼진 것으로
        #expect(writes == [true, false])
    }
}

@Suite struct MenuKeyEquivalentTests {
    @Test func specialKeysUseSystemMenuGlyphs() {
        let optionTab = Shortcut(keyCode: UInt32(kVK_Tab), carbonModifiers: UInt32(optionKey)).menuKeyEquivalent
        #expect(optionTab?.key == "\t")
        #expect(optionTab?.modifiers == .option)
        let left = Shortcut(keyCode: UInt32(kVK_LeftArrow), carbonModifiers: UInt32(controlKey | cmdKey)).menuKeyEquivalent
        #expect(left?.key == String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)))
        #expect(left?.modifiers == [.control, .command])
        let f5 = Shortcut(keyCode: UInt32(kVK_F5), carbonModifiers: UInt32(shiftKey | optionKey)).menuKeyEquivalent
        #expect(f5?.key == String(Character(UnicodeScalar(NSF5FunctionKey)!)))
        #expect(f5?.modifiers == [.shift, .option])
    }
}
