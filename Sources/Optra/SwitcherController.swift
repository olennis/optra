import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 키 입력을 받을 수 있는 테두리 없는 전체 화면 패널.
/// nonactivating 이라서 Optra 가 앞으로 나오지 않고, 닫으면 원래 앱이 그대로 포커스를 유지한다.
final class SwitcherPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    var keyUpHandler: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        if event.type == .keyUp { keyUpHandler?(event) }
        super.sendEvent(event)
    }
}

@MainActor
final class SwitcherController: NSObject, NSWindowDelegate {
    let model = SwitcherModel()
    var onOpenSettings: (() -> Void)?

    private enum Phase { case closed, loading, open, closing }

    private var panel: SwitcherPanel?
    private var phase = Phase.closed
    var isOpen: Bool { phase != .closed }

    /// 단축키를 눌렀을 때: 닫혀 있으면 열고, 열려 있으면 다음 윈도우로 이동한다.
    /// 닫히는 중이면 키를 버리지 않는다: 그냥 닫던 중이면 그 자리에서 다시 펼치고, 창을 골라 닫던 중이면 다 닫힌 뒤 새로 연다.
    func toggle() {
        switch phase {
        case .open: model.moveSelection(by: 1)
        case .closed: show()
        case .closing: reenterWhileClosing()
        case .loading: break
        }
    }

    /// 전역 "다음 디스플레이" 단축키: 닫혀 있으면 다음 디스플레이에서 열고, 열려 있으면 다음 디스플레이로 옮긴다.
    func showNextDisplay() {
        switch phase {
        case .open: switchDisplay(by: 1)
        case .closed:
            pendingDisplayOffset = 1
            show()
        case .closing:
            // 다른 디스플레이로 여는 것은 다 닫힌 뒤 새로 연다.
            reopenAfterClose = true
            pendingDisplayOffset = 1
        case .loading: break
        }
    }

    /// 다음에 열 때 처음 디스플레이에서 몇 칸 옮겨서 열지
    private var pendingDisplayOffset = 0

    static let thumbnailPixels: CGFloat = 1200

    // MARK: 미리 준비

    private var refreshing = false
    private var refreshPending = false
    private var timer: Timer?

    /// 단축키를 누른 순간 할 일이 없도록, 패널과 윈도우 목록·미리보기를 평소에 준비해 둔다.
    func prepare() {
        panel = makePanel()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.requestPrewarm() }
            }
        }
        // 열린 채로 데스크탑이 바뀌면(⌃⌘→, 트랙패드 스와이프) 그 데스크탑의 윈도우로 다시 채운다.
        // 바탕화면은 데스크탑·화면 구성이 바뀔 때만 다시 찍는다 (앱을 바꿀 때마다 찍지 않는다).
        center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.model.wallpaperNeedsRefresh = true
                self?.followSpaceChange()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.model.wallpaperNeedsRefresh = true
                self?.requestPrewarm()
            }
        }
        // 새 윈도우·제목 변경 등 알림이 오지 않는 변화는 주기적으로 따라잡는다 (목록만, 캡처는 안 함).
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh(captureThumbnails: false) }
        }
        scheduleRefresh(captureThumbnails: true)
    }

    private var prewarmWork: DispatchWorkItem?
    /// 앱을 연달아 바꿀 때(⌘Tab 여러 번 등) 마지막 한 번만 찍도록 모아서 기다리는 시간
    nonisolated private static let prewarmDebounce: TimeInterval = 1.0

    /// 미리 찍기를 예약한다. 그사이 또 요청이 오면 처음부터 다시 기다린다.
    private func requestPrewarm(after delay: TimeInterval = SwitcherController.prewarmDebounce) {
        prewarmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRefresh(captureThumbnails: true, delay: 0) }
        }
        prewarmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleRefresh(captureThumbnails: Bool, delay: TimeInterval = 0.3) {
        // 선택기를 꺼 두었으면 백그라운드 수집·캡처를 하지 않는다.
        guard phase == .closed, Feature.switcher.isEnabled() else { return }
        if refreshing {
            refreshPending = refreshPending || captureThumbnails
            return
        }
        refreshing = true
        // 앱 전환 직후에는 새 윈도우가 다 그려질 시간을 조금 준다.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            let windows = WindowCatalog.shared.refresh()
            Task { @MainActor in
                self.refreshing = false
                if captureThumbnails, self.phase == .closed {
                    self.model.prewarmThumbnails(for: windows, maxPixelSize: Self.thumbnailPixels)
                }
                if self.refreshPending {
                    self.refreshPending = false
                    self.scheduleRefresh(captureThumbnails: true)
                }
            }
        }
    }

    // MARK: 열기

    func show() {
        guard phase == .closed else { return }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        // 빠른 길: 준비해 둔 목록으로 같은 프레임에 바로 띄운다.
        if let quick = WindowCatalog.shared.quickList() {
            present(WindowCatalog.applyPreferences(quick), frontmostPID: frontmostPID)
        } else {
            phase = .loading
        }

        // 정확한 목록은 뒤에서 다시 모아, 달라진 게 있을 때만 반영한다. (AX 호출은 메인 스레드 밖에서)
        DispatchQueue.global(qos: .userInteractive).async {
            let windows = WindowCatalog.applyPreferences(WindowCatalog.shared.refresh())
            Task { @MainActor in
                switch self.phase {
                case .loading: self.present(windows, frontmostPID: frontmostPID)
                case .open: withAnimation(MotionPolicy.listUpdate(reduceMotion: self.reduceMotion)) { self.model.update(windows) }
                case .closed, .closing: break
                }
            }
        }
    }

    private func present(_ windows: [WindowInfo], frontmostPID: pid_t?) {
        let displays = SwitcherDisplay.all()
        let offset = pendingDisplayOffset
        pendingDisplayOffset = 0
        guard var display = Self.initialDisplay(windows, frontmostPID: frontmostPID, displays: displays) else {
            phase = .closed
            return
        }
        if offset != 0, let index = displays.firstIndex(of: display) {
            display = displays[((index + offset) % displays.count + displays.count) % displays.count]
        }
        guard let screen = Self.screen(for: display) else {
            phase = .closed
            return
        }
        applyGeometry(of: screen)
        model.expanded = false
        model.raisedID = nil
        // 다른 디스플레이로 열 때는 "지금 쓰던 윈도우 건너뛰기"가 필요 없으니 그 화면의 맨 앞 윈도우를 고른다.
        model.load(windows, frontmostPID: offset == 0 ? frontmostPID : nil, displays: displays, display: display)
        model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        // 접힌 상태(카드가 실제 윈도우와 같은 자리·크기)를 확실히 먼저 그려 둔다.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        if reduceMotion { panel.alphaValue = 0 } // 펼쳐진 모습으로 바로 나타난다 (expandCards)
        panel.makeKeyAndOrderFront(nil)
        phase = .open
        openedSpace = Self.activeSpace()
        spaceChangedWhileOpen = false
        // 열려 있는 동안 트랙패드 좌우 스와이프로 데스크탑이 넘어가지 않게 한다 (설정에서 끄거나 권한이 없으면 예전처럼 따라간다).
        // 데스크탑 이동 단축키로 비켜 둔 동안(steppedAside)에도 phase 는 .open 이라 그대로 켜져 있다.
        GestureBlocker.shared.switcherDidOpen()

        // 카드가 실제 윈도우 위에 겹쳐진 상태에서 곧바로 Mission Control 배치로 펼쳐진다.
        // (접힌 상태가 먼저 한 번 그려져야 그 자리에서 출발하는 애니메이션이 된다)
        DispatchQueue.main.async { self.expandCards() }
    }

    /// 손쉬운 사용 > 동작 줄이기: 카드가 날아다니지 않고 제자리에서 나타나고 사라진다 (투명도만).
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static let fadeDuration = 0.15

    private func expandCards() {
        guard reduceMotion else {
            withAnimation(MotionPolicy.expand) { model.expanded = true }
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.expanded = true }
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = Self.fadeDuration; panel.animator().alphaValue = 1 }
    }

    /// 처음 펼칠 디스플레이: 지금 쓰고 있는 윈도우가 있는 화면. 없으면 메뉴 막대가 활성인 화면.
    private static func initialDisplay(_ windows: [WindowInfo], frontmostPID: pid_t?,
                                       displays: [SwitcherDisplay]) -> SwitcherDisplay? {
        if let frontmostPID,
           let focused = windows.filter({ $0.pid == frontmostPID && $0.location == .visible }).min(by: { $0.rank < $1.rank }),
           let owner = SwitcherDisplay.owner(of: focused.frame, among: displays) {
            return owner
        }
        if let main = (NSScreen.main ?? NSScreen.screens.first)?.displayID,
           let display = displays.first(where: { $0.id == main }) {
            return display
        }
        return displays.first
    }

    private static func screen(for display: SwitcherDisplay) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == display.id }
    }

    /// 패널이 덮을 화면에 맞춰 여백과 카드 영역을 정한다.
    private func applyGeometry(of screen: NSScreen) {
        // CoreGraphics 좌표(주 화면 왼쪽 위 원점)에서 이 화면의 원점
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        model.screenOrigin = CGPoint(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY)
        let visible = screen.visibleFrame
        let safe = EdgeInsets(top: max(screen.frame.maxY - visible.maxY, screen.safeAreaInsets.top),
                              leading: visible.minX - screen.frame.minX,
                              bottom: visible.minY - screen.frame.minY,
                              trailing: screen.frame.maxX - visible.maxX)
        if model.safeInsets != safe { model.safeInsets = safe }
        model.contentRect = SwitcherInsets.contentRect(size: screen.frame.size, safe: safe)
    }

    /// 열려 있는 선택기를 다음(또는 이전) 디스플레이로 옮겨 그 화면의 윈도우를 펼친다.
    private func switchDisplay(by delta: Int) {
        guard phase == .open else { return }
        let displays = SwitcherDisplay.all()
        guard displays.count > 1 else { return }
        let index = model.display.flatMap { current in displays.firstIndex { $0.id == current.id } } ?? 0
        let next = displays[((index + delta) % displays.count + displays.count) % displays.count]
        guard let screen = Self.screen(for: next), let panel else { return }

        applyGeometry(of: screen)
        panel.setFrame(screen.frame, display: false)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.switchDisplay(to: next) }
        model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)
    }

    /// 카드를 실제 윈도우 자리로 되돌리는 애니메이션 후 패널을 내린다.
    func close(activating window: WindowInfo? = nil) {
        guard phase == .open else { return }
        phase = .closing
        closingActivatedWindow = window != nil
        closeGeneration += 1
        let generation = closeGeneration
        GestureBlocker.shared.switcherDidClose()
        model.stopLiveThumbnails()
        if let window {
            model.selectedID = window.id
            model.raisedID = window.id
        }
        // 열린 뒤 데스크탑을 옮겨 왔다면, 그냥 닫아도 키 입력이 이전 데스크탑의 앱으로 돌아가
        // 화면이 되돌아가지 않도록 지금 데스크탑의 맨 앞 윈도우에 준다.
        let target = window ?? (spaceChangedWhileOpen ? model.frontVisibleWindow : nil)
        if let target {
            // 애니메이션이 끝날 때 실제 윈도우가 이미 맨 앞에 와 있도록 먼저 전환한다.
            DispatchQueue.global(qos: .userInteractive).async { WindowFocuser.focus(target) }
        }
        if reduceMotion, let panel {
            NSAnimationContext.runAnimationGroup { $0.duration = Self.fadeDuration; panel.animator().alphaValue = 0 }
        } else {
            // 열 때와 같은 튕김 없는 스프링으로 접는다. 다 접힐 즈음(남은 거리 1% 미만) 패널을 내린다.
            withAnimation(MotionPolicy.collapse) { model.expanded = false }
        }
        steppedAside = false
        DispatchQueue.main.asyncAfter(deadline: .now() + MotionPolicy.collapseHideDelay) {
            // 그사이 다시 펼쳤으면(reenterWhileClosing) 내리지 않는다.
            guard self.phase == .closing, self.closeGeneration == generation else { return }
            self.panel?.orderOut(nil)
            self.panel?.alphaValue = 1
            self.model.endSearch()
            self.phase = .closed
            if self.reopenAfterClose {
                self.reopenAfterClose = false
                self.show()
            } else {
                self.pendingDisplayOffset = 0
                self.requestPrewarm(after: 0.4) // 전환 결과를 다음 번을 위해 찍어 둔다
            }
        }
    }

    /// 닫는 중인지 구분하는 번호. 다시 펼치면 늘어나 예약해 둔 패널 내리기를 무효로 만든다.
    private var closeGeneration = 0
    /// 지금 닫기가 창을 골라서 닫는 것인지 (이미 그 창으로 전환을 보냈다)
    private var closingActivatedWindow = false
    /// 다 닫히면 곧바로 다시 열지
    private var reopenAfterClose = false

    /// 닫히는 중에 단축키를 다시 눌렀다 (apple-design 리뷰 D-06).
    private func reenterWhileClosing() {
        switch SwitcherReentry.action(closingActivatedWindow: closingActivatedWindow) {
        case .reopenAfterClose:
            reopenAfterClose = true
        case .resume:
            // 지금 보이는 자리에서 다시 펼친다. SwiftUI 애니메이션은 현재 값에서 이어서 움직인다.
            closeGeneration += 1
            phase = .open
            GestureBlocker.shared.switcherDidOpen()
            model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)
            panel?.makeKeyAndOrderFront(nil)
            if reduceMotion, let panel {
                NSAnimationContext.runAnimationGroup { $0.duration = Self.fadeDuration; panel.animator().alphaValue = 1 }
            } else {
                withAnimation(MotionPolicy.expand) { model.expanded = true }
            }
        }
    }

    // MARK: 데스크탑 전환

    /// 선택기를 연(또는 마지막으로 따라간) 데스크탑
    private var openedSpace: UInt64 = 0
    /// 열려 있는 동안 데스크탑을 옮겼는지
    private var spaceChangedWhileOpen = false

    private static func activeSpace() -> UInt64 { CGSGetActiveSpace(CGSMainConnectionID()) }

    /// 열린 채로 데스크탑이 바뀌면(⌃⌘→, 트랙패드 스와이프) 닫지 않고 그 데스크탑의 윈도우로 다시 채운다.
    /// 패널은 모든 데스크탑에 함께 있으므로 그대로 따라오고, 키 입력만 되찾는다.
    private func followSpaceChange() {
        guard phase == .open else { return }
        openedSpace = Self.activeSpace()
        spaceChangedWhileOpen = true
        lastSpaceFollow = Date()

        if steppedAside {
            // 단축키로 넘어왔다: 새 데스크탑의 윈도우 자리에서 다시 펼친다.
            model.refreshWallpaper()
            if let quick = WindowCatalog.shared.quickList().map(WindowCatalog.applyPreferences) {
                reexpand(with: quick)
            }
            DispatchQueue.global(qos: .userInteractive).async {
                let windows = WindowCatalog.applyPreferences(WindowCatalog.shared.refresh())
                Task { @MainActor in
                    guard self.phase == .open else { return }
                    if self.steppedAside { self.reexpand(with: windows) } else { self.model.update(windows) }
                    self.model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)
                }
            }
            return
        }

        panel?.makeKeyAndOrderFront(nil)
        DispatchQueue.global(qos: .userInteractive).async {
            let windows = WindowCatalog.applyPreferences(WindowCatalog.shared.refresh())
            Task { @MainActor in
                guard self.phase == .open else { return }
                withAnimation(MotionPolicy.listUpdate(reduceMotion: self.reduceMotion)) {
                    // 새 데스크탑에서는 "지금 쓰던 윈도우 건너뛰기"가 필요 없으니 맨 앞 윈도우를 고른다.
                    self.model.load(windows, frontmostPID: nil, displays: self.model.displays, display: self.model.display)
                }
                self.model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)
                self.model.refreshWallpaper()
                self.panel?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func activate(_ window: WindowInfo) {
        close(activating: window)
    }

    private func makePanel() -> SwitcherPanel {
        let panel = SwitcherPanel(contentRect: .zero,
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        // Dock·메뉴 막대 바로 아래: Mission Control 처럼 둘은 그대로 보이고 일반 윈도우만 덮는다.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }

        let view = SwitcherView(model: model,
                                onActivate: { [weak self] in self?.activate($0) },
                                onClose: { [weak self] in self?.close() })
        panel.contentView = NSHostingView(rootView: view)
        return panel
    }

    // 다른 앱을 클릭하는 등 포커스를 잃으면 닫는다.
    // 데스크탑 전환 중에는 macOS 가 새 데스크탑의 앱을 잠깐 앞으로 꺼내며 포커스를 가져가므로,
    // 데스크탑이 바뀌었거나 곧 바뀌는 경우엔 닫지 않고 키 입력을 되찾는다.
    func windowDidResignKey(_ notification: Notification) {
        guard phase == .open else { return }
        if Self.activeSpace() != openedSpace {
            panel?.makeKeyAndOrderFront(nil) // 전환 알림보다 먼저 왔다: 곧 followSpaceChange 가 채운다
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard self.phase == .open, self.panel?.isKeyWindow == false else { return }
            if Self.activeSpace() != self.openedSpace || self.spaceChangedRecently {
                self.panel?.makeKeyAndOrderFront(nil)
            } else {
                self.close()
            }
        }
    }

    /// 방금 데스크탑을 따라왔거나(0.6초) Optra 가 데스크탑 이동을 보냈다(1초):
    /// 그 직후의 포커스 이동은 전환 때문이다. 맨 끝 데스크탑에서 더 가려 하면 Dock 이 튕기며 포커스를 잠깐 가져간다.
    private var spaceChangedRecently: Bool {
        if let at = lastSpaceFollow, Date().timeIntervalSince(at) < 0.6 { return true }
        if let at = lastDesktopMove, Date().timeIntervalSince(at) < 1.0 { return true }
        return false
    }
    private var lastSpaceFollow: Date?
    private var lastDesktopMove: Date?

    // MARK: 데스크탑을 넘길 때

    /// 데스크탑을 넘기는 동안 선택기를 비켜 두었는지
    private var steppedAside = false

    /// 데스크탑 이동 단축키를 누른 순간.
    ///
    /// macOS 는 데스크탑을 넘길 때 화면 전체를 통째로 밀고, 모든 데스크탑에 붙어 있는 선택기는 양쪽에 똑같이 그려진다.
    /// 그래서 선택기를 띄운 채로는 어떻게 해도 어색하다. 선택기를 실제 윈도우 자리로 빠르게 접어 비켜 두고,
    /// macOS 가 실제 데스크탑을 넘기게 한 다음(처음부터 새 데스크탑이 보인다), 도착하면 그 데스크탑의 윈도우에서
    /// 다시 펼친다 (⌥Tab 으로 열 때와 같은 모습). 맨 끝 데스크탑이면 macOS 가 튕기므로 그대로 둔다.
    func beginDesktopMove(_ direction: DesktopSwitcher.Direction) {
        guard phase == .open, !steppedAside else { return }
        lastDesktopMove = Date()
        guard SpaceMap.current().neighbor(of: Int(Self.activeSpace()), by: direction == .right ? 1 : -1) != nil else { return }
        steppedAside = true
        model.stopLiveThumbnails()
        model.endSearch()
        if reduceMotion {
            panel?.alphaValue = 0
        } else {
            withAnimation(MotionPolicy.stepAside) { model.expanded = false }
        }
        // 다 접히면 화면에서 뺀다 (모든 데스크탑에 붙어 있어 넘기는 동안 양쪽에 그려지지 않도록). 키 입력은 유지한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + MotionPolicy.stepAsideDuration) {
            guard self.steppedAside else { return }
            self.panel?.alphaValue = 0
        }
        // 전환이 일어나지 않으면(다른 앱이 단축키를 가로채는 등) 그 자리에서 다시 펼친다.
        let space = Self.activeSpace()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard self.steppedAside, self.phase == .open, Self.activeSpace() == space else { return }
            self.reexpand(with: nil)
        }
    }

    /// 비켜 두었던 선택기를 (새 데스크탑의) 윈도우 자리에서 다시 펼친다.
    private func reexpand(with windows: [WindowInfo]?) {
        steppedAside = false
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            model.expanded = false
            model.raisedID = nil
            if let windows {
                // 새 데스크탑에서는 "지금 쓰던 윈도우 건너뛰기"가 필요 없으니 맨 앞 윈도우를 고른다.
                model.load(windows, frontmostPID: nil, displays: model.displays, display: model.display)
            }
        }
        panel?.contentView?.layoutSubtreeIfNeeded()
        panel?.displayIfNeeded()
        panel?.alphaValue = reduceMotion ? 0 : 1
        panel?.makeKeyAndOrderFront(nil)
        model.startLiveThumbnails(maxPixelSize: Self.thumbnailPixels)
        // 접힌 상태(카드가 실제 윈도우 자리)가 한 번 그려진 다음 펼친다.
        DispatchQueue.main.async { self.expandCards() }
    }

    // MARK: 키 처리

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let code = Int(event.keyCode)

        switch code {
        case kVK_Escape:
            if model.isSearching { model.endSearch() } else { close() }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let window = model.selected { activate(window) }
            return true
        case kVK_LeftArrow:
            model.moveSelection(by: -1, wrap: false)
            return true
        case kVK_RightArrow:
            model.moveSelection(by: 1, wrap: false)
            return true
        case kVK_UpArrow:
            model.moveVertically(-1)
            return true
        case kVK_DownArrow:
            model.moveVertically(1)
            return true
        case kVK_Tab:
            model.moveSelection(by: flags.contains(.shift) ? -1 : 1)
            return true
        case kVK_ANSI_Comma where flags == .command:
            close()
            onOpenSettings?()
            return true
        default:
            break
        }

        // 검색 중에는 나머지 키를 텍스트 필드로 보낸다.
        if model.isSearching { return false }

        if flags.isEmpty || flags == .shift {
            if code == kVK_Space {
                if let window = model.selected { activate(window) }
            } else if code == kVK_ANSI_Slash {
                model.beginSearch()
            } else if code == kVK_ANSI_Grave {
                switchDisplay(by: flags == .shift ? -1 : 1)
            } else if let window = model.window(forHintKeyCode: event.keyCode) {
                activate(window)
            }
        }
        return true
    }
}

enum Preferences {
    static let includeMinimized = "includeMinimized"
    static let includeOtherSpaces = "includeOtherSpaces"
    static let showMenuBarIcon = "showMenuBarIcon"

    static let settingsTab = "settingsTab"
    /// 앱마다 같은 글자 쓰기 (기본 꺼짐)
    static let fixedAppLetters = "fixedAppLetters"
    /// 시작 안내를 봤는지 (어떤 방식으로 닫든 기록)
    static let onboardingSeen = "onboardingSeen"
    /// 선택기가 열려 있는 동안 트랙패드 좌우 스와이프로 데스크탑이 넘어가지 않게 막기 (기본 켜짐)
    static let blockDesktopGestures = "blockDesktopGestures"
    /// 클릭 힌트 글자 크기 (HintSize.rawValue, 기본 보통)
    static let hintSize = "hintSize"

    /// 기본값은 등록만 하고 실제 설정 파일에는 쓰지 않는다 (사용자가 바꾼 값만 저장된다).
    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        // 선택기는 기본으로 지금 데스크탑의 윈도우만 보여 준다. 다른 데스크탑은 설정에서 켠다.
        var values: [String: Any] = [includeMinimized: true, includeOtherSpaces: false, showMenuBarIcon: true,
                                     fixedAppLetters: false, blockDesktopGestures: true,
                                     hintSize: HintSize.defaultValue.rawValue]
        values.merge(Feature.registrationDefaults) { current, _ in current }
        defaults.register(defaults: values)
    }
}

extension UserDefaults {
    /// KVO 로 지켜보기 위한 속성. 이름이 Preferences.showMenuBarIcon 키와 같아야 한다.
    @objc dynamic var showMenuBarIcon: Bool { bool(forKey: Preferences.showMenuBarIcon) }
}
