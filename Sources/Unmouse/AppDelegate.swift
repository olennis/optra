import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let switcher = SwitcherController()
    private let hints = HintController()
    private let scroller = ScrollController()
    private let settingsModel = SettingsModel()
    private var statusItem: NSStatusItem?
    /// 마지막으로 적용한 아이콘 표시 여부. isVisible 을 다시 읽어 비교하면 재귀가 생긴다 (updateStatusItemVisibility 참고).
    private var appliedMenuBarIconVisible: Bool?
    private var menuBarIconObservation: NSKeyValueObservation?
    private var settings: SettingsWindowController?
    private var openMenuItem: NSMenuItem?
    private var nextDisplayMenuItem: NSMenuItem?
    private var hintMenuItem: NSMenuItem?
    private var scrollMenuItem: NSMenuItem?
    /// 경고가 있을 때 메뉴 맨 위에 보이는 이유·설정 열기·구분선
    private var alertMenuItems: [NSMenuItem] = []
    private var alertSettingsItem: NSMenuItem?
    /// 마지막으로 아이콘에 반영한 경고 (바뀔 때만 아이콘을 다시 만든다)
    private var appliedAlert: StatusAlert??
    private var alertTimer: Timer?
    private var settingsChanges: Any?
    private var onboarding: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 무엇이든 저장하기 전에(아래 lastLaunchStatus, 메뉴 막대 아이콘 위치 등) 첫 실행인지 판단한다.
        let onboardingDecision = OnboardingPolicy.decide(saved: OnboardingPolicy.savedValues(), trusted: AXIsProcessTrusted())
        Preferences.registerDefaults()
        // 지난번에 데스크탑 이동용으로 잠깐 켠 시스템 단축키를 끄지 못하고 끝났으면 지금 되돌린다.
        SymbolicHotKeyGuard.shared.recoverAfterUnexpectedExit()
        buildMainMenu()
        buildStatusItem()
        updateStatusItemVisibility()
        // 설정 창의 "메뉴 막대에 아이콘 표시" 를 바꾸면 바로 반영한다. 이 키만 지켜보고, 다음 런루프에서 적용한다.
        menuBarIconObservation = UserDefaults.standard.observe(\.showMenuBarIcon) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateStatusItemVisibility() }
        }

        // 문제 진단용: `defaults read app.unmouse.Unmouse lastLaunchStatus`
        let trusted = AXIsProcessTrusted()
        UserDefaults.standard.set("accessibility=\(trusted) screenCapture=\(CGPreflightScreenCaptureAccess())", forKey: "lastLaunchStatus")
        Log.app.info("launch accessibility=\(trusted) screenCapture=\(CGPreflightScreenCaptureAccess())")
        switcher.prepare()
        switcher.onOpenSettings = { [weak self] in self?.showSettings() }
        settingsModel.onTryIt = { [weak self] in
            self?.settings?.close()
            self?.switcher.show()
        }
        settingsModel.onShowWelcome = { [weak self] in self?.showOnboarding() }

        hints.onNeedPermission = { [weak self] in self?.showPermissionSettings(for: .hints) }
        scroller.onNeedPermission = { [weak self] in self?.showPermissionSettings(for: .scroll) }
        // 세 모드는 한 번에 하나만 켜진다.
        HotKeyCenter.shared.handlers[.switcher] = { [weak self] in
            self?.hints.close()
            self?.scroller.close()
            self?.switcher.toggle()
        }
        HotKeyCenter.shared.handlers[.nextDisplay] = { [weak self] in
            self?.hints.close()
            self?.scroller.close()
            self?.switcher.showNextDisplay()
        }
        // 세 손가락 좌우 쓸기와 같은 데스크탑(Space) 전환.
        // 선택기는 닫지 않는다: 열려 있으면 새 데스크탑으로 따라가 그 데스크탑의 윈도우를 보여 준다 (followSpaceChange).
        for (slot, direction) in [(HotKeySlot.previousDesktop, DesktopSwitcher.Direction.left), (.nextDesktop, .right)] {
            HotKeyCenter.shared.handlers[slot] = { [weak self] in
                guard let self else { return }
                self.switcher.beginDesktopMove(direction)
                self.hints.close()
                self.scroller.close()
                if !DesktopSwitcher.move(direction) { self.showPermissionSettings(for: slot) }
            }
        }
        // 선택기가 열려 있으면 힌트·스크롤은 열지 않는다. 아무 반응이 없으면 고장으로 보이므로 이유를 짧게 알린다.
        HotKeyCenter.shared.handlers[.hints] = { [weak self] in
            guard let self else { return }
            guard !self.switcher.isOpen else { return ToastCenter.shared.show(.closeSwitcherFirst) }
            self.scroller.close()
            self.hints.toggle()
        }
        HotKeyCenter.shared.handlers[.scroll] = { [weak self] in
            guard let self else { return }
            guard !self.switcher.isOpen else { return ToastCenter.shared.show(.closeSwitcherFirst) }
            self.hints.close()
            self.scroller.toggle()
        }
        // 꺼 둔 기능의 단축키는 등록하지 않는다 (다른 앱이 쓸 수 있도록, 설정 창이 저절로 뜨지 않도록).
        let enabled = Feature.enabled()
        var registered = true
        for slot in FeaturePolicy.activeSlots(enabled: enabled) where !HotKeyCenter.shared.register(Shortcut.load(slot), for: slot) {
            registered = false
            settingsModel.shortcutErrors[slot] = L10n.format("Could not register %@. Please choose another shortcut.", Shortcut.load(slot).display)
        }

        // 메뉴 막대 "!" 배지: 권한·단축키 문제. 권한은 시스템 설정에서 바뀌므로 가끔 다시 본다.
        updateStatusAlert()
        alertTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateStatusAlert() }
        }
        settingsChanges = settingsModel.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateStatusAlert() } }
        }

        switch onboardingDecision {
        case .none: break
        case .markOnly: OnboardingPolicy.markSeen()
        case .toast:
            OnboardingPolicy.markSeen()
            let shortcuts = Feature.allCases.filter(enabled.contains).map { ($0, Shortcut.load($0.slots[0])) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ToastCenter.shared.show(.ready(shortcuts)) }
        case .window: showOnboarding()
        }

        // 단축키를 등록하지 못했거나, 권한이 없어 아예 못 쓰는 기능이 켜져 있으면 설정 창으로 안내한다.
        // 시작 안내 창이 떴으면 그 창이 권한을 안내하므로 설정 창을 겹쳐 띄우지 않는다.
        if !registered {
            openSettings(tab: .shortcuts)
        } else if onboardingDecision != .window, FeaturePolicy.shouldPromptForAccessibility(trusted: trusted, enabled: enabled) {
            openSettings(tab: .permissions)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SymbolicHotKeyGuard.shared.restoreAll()
    }

    // MARK: 시작 안내

    private func showOnboarding() {
        if let onboarding {
            onboarding.show()
            return
        }
        let model = OnboardingModel()
        model.onAllow = { [weak self] in self?.openSettings(tab: .permissions) }
        model.onTry = { [weak self] in
            self?.onboarding?.close()
            if Feature.switcher.isEnabled() { self?.switcher.show() }
        }
        let controller = OnboardingWindowController(model: model)
        controller.onClose = { [weak self] launchAtLogin in
            guard let self else { return }
            OnboardingPolicy.markSeen()
            if launchAtLogin, !self.settingsModel.launchAtLogin { self.settingsModel.setLaunchAtLogin(true) }
            self.onboarding = nil
        }
        onboarding = controller
        // 다른 방법으로 끝나도(종료 등) 다시 뜨지 않도록 띄우는 순간 기록한다.
        OnboardingPolicy.markSeen()
        controller.show()
    }

    /// 이미 실행 중일 때 Spotlight 등에서 다시 열면 설정 창을 보여 준다 (마우스 없이 설정에 들어가는 방법).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: 메뉴 막대

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image(alert: nil)

        let menu = NSMenu()
        // 경고가 있을 때만 보이는 맨 위 묶음: 이유 / 설정 열기 / 구분선
        let reason = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        reason.isEnabled = false
        reason.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        let openAlertSettings = NSMenuItem(title: "", action: #selector(openAlertSettings), keyEquivalent: "")
        openAlertSettings.target = self
        alertSettingsItem = openAlertSettings
        alertMenuItems = [reason, openAlertSettings, .separator()]
        alertMenuItems.forEach { $0.isHidden = true; menu.addItem($0) }
        let open = NSMenuItem(title: L10n.text("Open Window Switcher"), action: #selector(openSwitcher), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        openMenuItem = open
        let nextDisplay = NSMenuItem(title: L10n.text("Switch to Next Display"), action: #selector(openSwitcherOnNextDisplay), keyEquivalent: "")
        nextDisplay.target = self
        menu.addItem(nextDisplay)
        nextDisplayMenuItem = nextDisplay
        let hint = NSMenuItem(title: L10n.text("Show Click Hints"), action: #selector(showHints), keyEquivalent: "")
        hint.target = self
        menu.addItem(hint)
        hintMenuItem = hint
        let scroll = NSMenuItem(title: L10n.text("Keyboard Scroll Mode"), action: #selector(startScrolling), keyEquivalent: "")
        scroll.target = self
        menu.addItem(scroll)
        scrollMenuItem = scroll
        menu.addItem(.separator())
        let settings = NSMenuItem(title: L10n.text("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L10n.text("Quit Unmouse"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    /// 아이콘을 숨겨도 앱은 계속 실행되고, Spotlight 에서 다시 실행하면 설정 창이 열린다.
    ///
    /// isVisible 을 바꾸면 AppKit 이 그 값을 UserDefaults 에 저장하면서 변경 알림을 동기로 보낸다.
    /// 그 시점엔 isVisible 이 아직 이전 값이라, isVisible 과 비교하면 같은 설정을 끝없이 반복하다 스택이 넘친다.
    /// 그래서 마지막으로 적용한 값과 비교하고, 바꾸기 전에 먼저 기록한다.
    private func updateStatusItemVisibility() {
        let visible = UserDefaults.standard.showMenuBarIcon
        guard let statusItem, appliedMenuBarIconVisible != visible else { return }
        appliedMenuBarIconVisible = visible
        statusItem.isVisible = visible
    }

    /// 설정 창에서 ⌘W / ⌘Q / 복사·붙여넣기가 동작하려면 메인 메뉴가 있어야 한다.
    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.text("Quit Unmouse"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // 선택기 검색창에서 ⌘X / ⌘C / ⌘V / ⌘A / ⌘Z 가 필드 편집기에 닿으려면 편집 메뉴가 있어야 한다.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.text("Edit"))
        editMenu.addItem(withTitle: L10n.text("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L10n.text("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.text("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.text("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.text("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.text("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.text("Window"))
        windowMenu.addItem(withTitle: L10n.text("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // 설정 창 탭 이동. ⌘1~⌘3 은 권한 버튼이 쓰므로 Safari 탭처럼 ⌘⇧[ / ⌘⇧] 를 쓴다.
        windowMenu.addItem(.separator())
        let previousTab = windowMenu.addItem(withTitle: L10n.text("Show Previous Tab"), action: #selector(showPreviousSettingsTab), keyEquivalent: "{")
        previousTab.target = self
        let nextTab = windowMenu.addItem(withTitle: L10n.text("Show Next Tab"), action: #selector(showNextSettingsTab), keyEquivalent: "}")
        nextTab.target = self
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    // MARK: 메뉴 막대 경고

    private var statusAlert: StatusAlert? {
        // 단축키를 새로 녹화하는 동안은 모두 잠시 해제돼 있으므로 등록 상태를 보지 않는다.
        let unregistered = settingsModel.recordingSlot == nil
            ? Set(HotKeySlot.allCases.filter { HotKeyCenter.shared.current[$0] == nil }) : []
        return StatusAlert.current(trusted: AXIsProcessTrusted(), enabled: Feature.enabled(), unregistered: unregistered)
    }

    private func updateStatusAlert() {
        guard settingsModel.recordingSlot == nil else { return }
        let alert = statusAlert
        if let appliedAlert, appliedAlert == alert { return }
        appliedAlert = .some(alert)
        statusItem?.button?.image = StatusIcon.image(alert: alert)
        alertMenuItems.forEach { $0.isHidden = alert == nil }
        alertMenuItems.first?.title = alert?.reason ?? ""
        alertSettingsItem?.title = alert == .shortcuts ? L10n.text("Open Shortcuts Settings…") : L10n.text("Open Permissions Settings…")
    }

    @objc private func openAlertSettings() {
        openSettings(tab: statusAlert?.settingsTab ?? .permissions)
    }

    @objc private func openSwitcher() {
        switcher.show()
    }

    @objc private func openSwitcherOnNextDisplay() {
        switcher.showNextDisplay()
    }

    @objc private func showHints() {
        // 메뉴가 닫히고 원래 앱이 다시 앞에 온 뒤에 훑는다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.hints.toggle() }
    }

    @objc private func startScrolling() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.scroller.toggle() }
    }

    // MARK: 설정 창

    /// 손쉬운 사용 권한이 없어 기능을 못 쓸 때: 권한 탭을 열고 어떤 기능이 왜 안 되는지 맨 위에 보여 준다.
    private func showPermissionSettings(for slot: HotKeySlot) {
        settingsModel.blockedFeature = slot
        openSettings(tab: .permissions)
    }

    @objc func showSettings() {
        openSettings(tab: nil)
    }

    /// tab 이 nil 이면 마지막으로 본 탭
    private func openSettings(tab: SettingsTab?) {
        if settings == nil { settings = SettingsWindowController(model: settingsModel) }
        settings?.show(tab: tab)
    }

    @objc private func showPreviousSettingsTab() { settings?.selectAdjacentTab(-1) }
    @objc private func showNextSettingsTab() { settings?.selectAdjacentTab(1) }
}

extension AppDelegate: NSMenuDelegate, NSMenuItemValidation {
    func menuNeedsUpdate(_ menu: NSMenu) {
        updateStatusAlert()
        // 꺼 둔 기능은 메뉴에서도 숨긴다. 단축키는 제목에 붙이지 않고 시스템 방식으로 오른쪽에 정렬해 보여 준다.
        let enabled = Feature.enabled()
        let items: [(NSMenuItem?, HotKeySlot, Bool)] = [
            (openMenuItem, .switcher, enabled.contains(.switcher)),
            (nextDisplayMenuItem, .nextDisplay, NSScreen.screens.count > 1 && enabled.contains(.switcher)),
            (hintMenuItem, .hints, enabled.contains(.hints)),
            (scrollMenuItem, .scroll, enabled.contains(.scroll)),
        ]
        for (item, slot, visible) in items {
            guard let item else { continue }
            item.isHidden = !visible
            let key = Shortcut.load(slot).menuKeyEquivalent
            item.keyEquivalent = key?.key ?? ""
            item.keyEquivalentModifierMask = key?.modifiers ?? []
        }
    }

    /// 탭 이동 메뉴는 설정 창이 앞에 있을 때만 (선택기 등에서 ⌘⇧[ 를 가로채지 않도록)
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(showPreviousSettingsTab), #selector(showNextSettingsTab):
            settings?.window.isKeyWindow == true
        default:
            true
        }
    }
}
