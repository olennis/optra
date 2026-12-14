import Foundation
import Testing
@testable import Unmouse

// 데스크탑 스와이프 막기의 순수 로직. 실제 이벤트 탭은 만들지 않는다.

private func dock(_ phase: Int64, motion: Int64 = 1, hid: Int64 = 23, type: UInt32 = 30) -> DockSwipeSample {
    DockSwipeSample(type: type, hidType: hid, phase: phase, motion: motion)
}

private let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4, cancelled: Int64 = 8

@Suite struct DockSwipeSampleTests {
    @Test func recognisesHorizontalDockSwipe() {
        let sample = dock(began)
        #expect(sample.isDockSwipe)
        #expect(sample.phase == .began)
        #expect(sample.motion == .horizontal)
    }

    @Test func otherEventsAreNotDockSwipes() {
        #expect(!dock(began, type: 29).isDockSwipe)  // 제스처 묶음 이벤트(29)는 판단하지 않는다
        #expect(!dock(began, hid: 16).isDockSwipe)   // 다른 HID 제스처 (페이지 넘기기 등)
        #expect(!dock(began, hid: 0).isDockSwipe)
    }

    @Test func phasesAndMotions() {
        #expect(dock(changed).phase == .changed)
        #expect(dock(ended).phase == .ended)
        #expect(dock(cancelled).phase == .cancelled)
        #expect(dock(128).phase == .other) // 시작 가능
        #expect(dock(began, motion: 2).motion == .vertical)
        #expect(dock(began, motion: 0).motion == .unknown)
    }
}

@Suite struct SwipeBlockStateTests {
    @Test func swallowsAHorizontalSwipeStartedWhileOpenUntilItEnds() {
        var state = SwipeBlockState()
        do { let decision = state.handle(dock(began), isOpen: true, now: 0); #expect(decision == .swallow) }
        do { let decision = state.handle(dock(changed, motion: 0), isOpen: true, now: 0.1); #expect(decision == .swallow) } // 진행 중엔 방향 값이 없어도
        do { let decision = state.handle(dock(ended), isOpen: true, now: 0.2); #expect(decision == .swallow) }
        #expect(!state.swallowing)
        #expect(state.canStop(isOpen: false))
    }

    @Test func keepsSwallowingAfterTheSwitcherClosesMidGesture() {
        var state = SwipeBlockState()
        _ = state.handle(dock(began), isOpen: true, now: 0)
        do { let decision = state.handle(dock(changed), isOpen: false, now: 0.1); #expect(decision == .swallow) }
        #expect(!state.canStop(isOpen: false)) // 끝날 때까지 탭을 끄지 않는다
        do { let decision = state.handle(dock(cancelled), isOpen: false, now: 0.2); #expect(decision == .swallow) }
        #expect(state.canStop(isOpen: false))
        // 그다음 제스처는 닫힌 상태라 통과
        do { let decision = state.handle(dock(began), isOpen: false, now: 0.3); #expect(decision == .pass) }
    }

    @Test func passesVerticalPageAndPinchAndAmbiguous() {
        var state = SwipeBlockState()
        do { let decision = state.handle(dock(began, motion: 2), isOpen: true, now: 0); #expect(decision == .pass) } // Mission Control·앱 Exposé
        do { let decision = state.handle(dock(changed, motion: 2), isOpen: true, now: 0.1); #expect(decision == .pass) }
        do { let decision = state.handle(dock(began, hid: 16), isOpen: true, now: 0.2); #expect(decision == .pass) } // 페이지 넘기기 등 다른 제스처
        do { let decision = state.handle(dock(began, type: 29), isOpen: true, now: 0.3); #expect(decision == .pass) }
        do { let decision = state.handle(dock(began, motion: 0), isOpen: true, now: 0.4); #expect(decision == .pass) } // 방향을 모르면 통과
        #expect(!state.swallowing)
    }

    @Test func gestureStartedBeforeOpeningPassesToTheEnd() {
        var state = SwipeBlockState()
        // 시작을 보지 못한 제스처: 열린 뒤에 진행·끝 이벤트만 온다
        do { let decision = state.handle(dock(changed), isOpen: true, now: 0); #expect(decision == .pass) }
        do { let decision = state.handle(dock(ended), isOpen: true, now: 0.1); #expect(decision == .pass) }
    }

    @Test func safetyReleaseWhenTheEndIsMissed() {
        var state = SwipeBlockState()
        _ = state.handle(dock(began), isOpen: true, now: 0)
        do { let decision = state.handle(dock(changed), isOpen: true, now: 1.0); #expect(decision == .swallow) }
        // 마지막으로 삼킨 뒤 1.5초가 넘게 아무 이벤트가 없었다: 풀리고, 시작이 아닌 이벤트는 통과
        do { let decision = state.handle(dock(changed), isOpen: false, now: 1.0 + SwipeBlockState.releaseAfter + 0.1); #expect(decision == .pass) }
        #expect(!state.swallowing)
    }
}

@Suite struct TapReenablePolicyTests {
    @Test func reenablesOnlyWhenNeededAndGivesUpWhenRepeated() {
        var policy = TapReenablePolicy()
        do { let result = policy.shouldReenable(needed: false, now: 0); #expect(!result) } // 닫혀 있고 삼키는 중도 아니면 다시 켜지 않는다
        for i in 0..<TapReenablePolicy.maxReenables {
            do { let result = policy.shouldReenable(needed: true, now: Double(i)); #expect(result) }
        }
        do { let result = policy.shouldReenable(needed: true, now: 3); #expect(!result) } // 짧은 시간에 반복: 포기
        do { let result = policy.shouldReenable(needed: true, now: 3 + TapReenablePolicy.window); #expect(result) } // 시간이 지나면 다시
        policy.reset()
        do { let result = policy.shouldReenable(needed: true, now: 14); #expect(result) }
    }
}

@Suite(.serialized) struct GesturePreferenceTests {
    @Test func blockingIsOnByDefaultWithoutWritingPreferences() {
        let defaults = UserDefaults(suiteName: "UnmouseTests.\(UUID().uuidString)")!
        Preferences.registerDefaults(defaults)
        #expect(defaults.bool(forKey: Preferences.blockDesktopGestures))
        #expect(defaults.volatileDomain(forName: UserDefaults.argumentDomain)[Preferences.blockDesktopGestures] == nil)
    }
}
