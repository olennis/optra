import AppKit
import os

// 창 선택기가 열려 있는 동안 트랙패드 좌우 스와이프로 데스크탑(Space)이 넘어가지 않게 막는다.
//
// 트랙패드의 Space 전환은 창과 무관하게 Dock 이 처리하므로, 선택기 창이 제스처를 받아 흡수할 수 없다.
// 그래서 이벤트 탭을 걸고 "Dock 제어(30) + 제스처 종류 DockSwipe(23) + 가로" 인 이벤트만 버린다.
// - 마스크는 제스처(29)·Dock 제어(30) 두 가지뿐이다. 키보드·마우스·스크롤은 보지 않는다.
//   그래서 입력 모니터링이 아니라 손쉬운 사용 권한만 쓴다 (권한이 없으면 탭이 만들어지지 않고 예전처럼 따라간다).
// - 탭은 한 번만 만들고, 선택기가 열려 있을 때만 켠다. 콜백은 전용 스레드에서 돈다.
// - 이벤트 종류 30 과 필드 번호는 문서화되지 않은 값이다 (공개된 역공학 자료 기준). 판별이 애매하면 항상 통과시킨다.
//   실기기 확인은 디버그 빌드의 `Unmouse --log-gestures` 로 한다.

// MARK: - 이벤트 판별 (순수 로직, 단위 테스트 대상)

/// 탭에서 읽은 값 중 판단에 쓰는 것만
struct DockSwipeSample: Equatable {
    enum Phase: Equatable { case began, changed, ended, cancelled, other }
    enum Motion: Equatable { case horizontal, vertical, unknown }

    /// Dock 제어 이벤트이면서 제스처 종류가 DockSwipe(세 손가락 좌우·위아래)인지
    var isDockSwipe: Bool
    var phase: Phase
    var motion: Motion

    // 비공개 이벤트 형식 (CGSInternal 의 CGSEvent 정의와 같은 값)
    static let gestureEventType: UInt32 = 29       // NSEventTypeGesture
    static let dockControlEventType: UInt32 = 30   // kCGSEventDockControl
    static let hidTypeField: UInt32 = 110          // 제스처의 HID 이벤트 종류
    static let swipeMotionField: UInt32 = 123      // 1 가로, 2 세로
    static let phaseField: UInt32 = 132            // 1 시작, 2 진행, 4 끝, 8 취소, 128 시작 가능
    static let dockSwipeHIDType: Int64 = 23        // kIOHIDEventTypeDockSwipe
    /// 디버그 로그에 함께 남기는 필드 (진행률·속도 등)
    static let loggedFields: [UInt32] = [55, 110, 119, 123, 124, 125, 129, 130, 132, 134, 135]

    init(isDockSwipe: Bool, phase: Phase, motion: Motion) {
        self.isDockSwipe = isDockSwipe
        self.phase = phase
        self.motion = motion
    }

    /// 탭으로 받은 원시 값에서 만든다. 다른 종류(29, 페이지 넘기기·핀치 등)는 isDockSwipe == false.
    init(type: UInt32, hidType: Int64, phase: Int64, motion: Int64) {
        isDockSwipe = type == Self.dockControlEventType && hidType == Self.dockSwipeHIDType
        switch phase {
        case 1: self.phase = .began
        case 2: self.phase = .changed
        case 4: self.phase = .ended
        case 8: self.phase = .cancelled
        default: self.phase = .other
        }
        switch motion {
        case 1: self.motion = .horizontal
        case 2: self.motion = .vertical
        default: self.motion = .unknown
        }
    }

    init(event: CGEvent, type: UInt32) {
        func field(_ raw: UInt32) -> Int64 {
            guard let field = CGEventField(rawValue: raw) else { return 0 }
            return event.getIntegerValueField(field)
        }
        self.init(type: type, hidType: field(Self.hidTypeField), phase: field(Self.phaseField), motion: field(Self.swipeMotionField))
    }
}

/// 진행 중인 제스처를 따라가며 버릴지 정한다.
/// - 선택기가 열린 동안 "시작"된 가로 DockSwipe 만 삼키고, 그 제스처는 선택기가 닫혀도 끝·취소까지 계속 삼킨다
///   (뒷부분만 Dock 에 넘어가면 Dock 이 중간 상태에 걸릴 수 있다).
/// - 끝 이벤트를 놓쳐도 마지막으로 삼킨 뒤 releaseAfter 초가 지나면 풀린다.
/// - 선택기가 열리기 전에 시작된 제스처(시작을 보지 못한 것)는 끝까지 통과시킨다.
struct SwipeBlockState {
    enum Decision: Equatable { case pass, swallow }

    static let releaseAfter: TimeInterval = 1.5

    private(set) var swallowing = false
    private var lastSwallowed: TimeInterval = 0

    mutating func handle(_ sample: DockSwipeSample, isOpen: Bool, now: TimeInterval) -> Decision {
        guard sample.isDockSwipe else { return .pass }
        if swallowing, now - lastSwallowed > Self.releaseAfter {
            swallowing = false // 안전장치: 끝 이벤트를 놓쳤다
        }
        if swallowing {
            lastSwallowed = now
            if sample.phase == .ended || sample.phase == .cancelled { swallowing = false }
            return .swallow
        }
        guard sample.phase == .began, isOpen, sample.motion == .horizontal else { return .pass }
        swallowing = true
        lastSwallowed = now
        return .swallow
    }

    /// 지금 탭을 꺼도 되는지 (선택기가 닫혔고 삼키는 중인 제스처가 없다)
    func canStop(isOpen: Bool) -> Bool { !isOpen && !swallowing }
}

/// 시스템이 탭을 꺼 버렸을 때(시간 초과·사용자 입력) 다시 켤지. 짧은 시간에 반복되면 포기한다.
struct TapReenablePolicy {
    static let window: TimeInterval = 10
    static let maxReenables = 3

    private var recent: [TimeInterval] = []

    mutating func shouldReenable(needed: Bool, now: TimeInterval) -> Bool {
        guard needed else { return false }
        recent = recent.filter { now - $0 < Self.window }
        guard recent.count < Self.maxReenables else { return false }
        recent.append(now)
        return true
    }

    mutating func reset() { recent = [] }
}

// MARK: - 이벤트 탭

final class GestureBlocker: @unchecked Sendable {
    static let shared = GestureBlocker()

    /// 선택기가 열려 있고 막기를 켰는지 (메인 스레드가 쓰고 탭 스레드가 읽는다)
    private let open = OSAllocatedUnfairLock(initialState: false)

    // 아래는 탭 스레드에서만 다룬다 (만들 때 한 번은 메인 스레드가 기다리며 받는다).
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var state = SwipeBlockState()
    private var reenable = TapReenablePolicy()

    /// 탭을 만들려다 실패했는지 (권한 없음). 권한이 생기면 다음에 열 때 다시 시도한다.
    private var creationFailed = false

    private var isOpen: Bool { open.withLock { $0 } }

    /// 선택기를 열었을 때. 설정에서 끄거나 손쉬운 사용 권한이 없으면 아무것도 하지 않는다 (트랙패드로 넘기면 따라간다).
    @MainActor
    func switcherDidOpen() {
        guard UserDefaults.standard.bool(forKey: Preferences.blockDesktopGestures), AXIsProcessTrusted(),
              let runLoop = ensureTap() else { return }
        open.withLock { $0 = true }
        perform(on: runLoop) { blocker in
            blocker.reenable.reset()
            if let tap = blocker.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
    }

    /// 선택기를 닫기 시작할 때. 삼키는 중인 제스처가 있으면 그 제스처가 끝날 때 탭이 스스로 꺼진다.
    @MainActor
    func switcherDidClose() {
        guard open.withLock({ let was = $0; $0 = false; return was }), let runLoop else { return }
        perform(on: runLoop) { blocker in
            if blocker.state.canStop(isOpen: blocker.isOpen), let tap = blocker.tap { CGEvent.tapEnable(tap: tap, enable: false) }
        }
    }

    private func perform(on runLoop: CFRunLoop, _ work: @escaping (GestureBlocker) -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { work(self) }
        CFRunLoopWakeUp(runLoop)
    }

    /// 전용 스레드에 탭을 만든다 (꺼진 상태로). 만들지 못하면 nil.
    @MainActor
    private func ensureTap() -> CFRunLoop? {
        if let runLoop { return runLoop }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let mask = (CGEventMask(1) << CGEventMask(DockSwipeSample.gestureEventType))
                | (CGEventMask(1) << CGEventMask(DockSwipeSample.dockControlEventType))
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: mask, callback: gestureTapCallback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
                ready.signal()
                return
            }
            CGEvent.tapEnable(tap: tap, enable: false)
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            self.tap = tap
            self.runLoop = CFRunLoopGetCurrent()
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "app.unmouse.gesture-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        guard ready.wait(timeout: .now() + 1) == .success, let runLoop else {
            if !creationFailed { Log.gesture.notice("gesture tap unavailable; desktop swipes are not held back") }
            creationFailed = true
            return nil
        }
        creationFailed = false
        Log.gesture.info("gesture tap created")
        return runLoop
    }

    /// 탭 스레드에서 이벤트마다 불린다.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let raw = type.rawValue
        if raw == CGEventType.tapDisabledByTimeout.rawValue || raw == CGEventType.tapDisabledByUserInput.rawValue {
            let needed = isOpen || state.swallowing
            if reenable.shouldReenable(needed: needed, now: ProcessInfo.processInfo.systemUptime), let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                Log.gesture.notice("gesture tap re-enabled after system disabled it (\(raw, privacy: .public))")
            } else if needed {
                Log.gesture.error("gesture tap disabled repeatedly; desktop swipes are not held back until next open")
            }
            return Unmanaged.passUnretained(event)
        }
        let sample = DockSwipeSample(event: event, type: raw)
        let wasSwallowing = state.swallowing
        let open = isOpen
        let decision = state.handle(sample, isOpen: open, now: ProcessInfo.processInfo.systemUptime)
        if decision == .swallow, !wasSwallowing { Log.gesture.debug("holding back a horizontal desktop swipe") }
        if state.canStop(isOpen: open), let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        return decision == .swallow ? nil : Unmanaged.passUnretained(event)
    }
}

private func gestureTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<GestureBlocker>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
}
