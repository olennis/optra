import AppKit
import Combine
import SwiftUI

/// esc 로 닫히는 설정 창 (하단 버튼 바 없이 ⌘W / esc 로 닫는다)
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// 설정 창: 시스템 툴바 탭(일반 / 단축키 / 권한 / 키 안내) + 고른 탭의 SwiftUI 내용.
///
/// 앱이 SwiftUI App 생명주기가 아니라서 SwiftUI `Settings` 장면의 툴바 탭을 쓸 수 없다.
/// 그 대신 같은 모양을 내는 시스템 NSToolbar(.preference 스타일)를 쓴다.
/// 창 폭은 고정, 높이는 탭 내용에 맞추되(위쪽 가장자리 고정) 최대 높이를 넘으면 내용이 스크롤된다.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    static let width: CGFloat = 560
    static let maxHeight: CGFloat = 560

    let model: SettingsModel
    let window: NSWindow
    private let content: NSHostingView<SettingsView>
    /// 화면에 붙이지 않고 내용 높이만 재는 용도 (표시용 뷰는 창 크기를 따르게 해 두었으므로)
    private let measurer: NSHostingView<SettingsView>
    private var changes: AnyCancellable?
    /// 마지막 탭을 설정에 기억할지 (개발용 렌더링에서는 끈다)
    private let remembersTab: Bool

    init(model: SettingsModel, remembersTab: Bool = true) {
        self.model = model
        self.remembersTab = remembersTab
        content = NSHostingView(rootView: SettingsView(model: model))
        content.sizingOptions = []
        measurer = NSHostingView(rootView: SettingsView(model: model))
        window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.delegate = self
        let toolbar = NSToolbar(identifier: "UnmouseSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        // 탭·권한·오류 문구가 바뀌면 다음 런루프에서 제목·툴바·높이를 맞춘다.
        changes = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.syncChrome(animated: true) } }
        }
        syncChrome(animated: false)
        window.center()
    }

    /// 창을 띄운다. tab 을 주면 그 탭으로 (권한 이유로 열 때 등).
    func show(tab: SettingsTab? = nil) {
        if let tab { model.tab = tab }
        model.startPolling()
        syncChrome(animated: false)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window.close() }

    /// ⌘⇧[ / ⌘⇧] : 이전 / 다음 탭
    func selectAdjacentTab(_ delta: Int) {
        let all = SettingsTab.allCases
        guard let index = all.firstIndex(of: model.tab) else { return }
        model.tab = all[(index + delta + all.count) % all.count]
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
    }

    // MARK: 제목·툴바·높이

    private func syncChrome(animated: Bool) {
        let tab = model.tab
        window.title = tab.title
        if remembersTab { UserDefaults.standard.set(tab.rawValue, forKey: Preferences.settingsTab) } // 다음에 열 때 마지막 탭으로
        if let toolbar = window.toolbar {
            toolbar.selectedItemIdentifier = NSToolbarItem.Identifier(tab.rawValue)
            // 권한이 모자라면 다른 탭에 있어도 권한 탭 아이콘으로 알린다.
            let missing = !model.accessibilityGranted || !model.screenCaptureGranted
            let symbol = missing ? "exclamationmark.shield" : SettingsTab.permissions.symbol
            toolbar.items.first { $0.itemIdentifier.rawValue == SettingsTab.permissions.rawValue }?.image =
                NSImage(systemSymbolName: symbol, accessibilityDescription: SettingsTab.permissions.title)
        }
        fitHeight(animated: animated)
    }

    private func fitHeight(animated: Bool) {
        measurer.layoutSubtreeIfNeeded()
        let height = min(max(measurer.fittingSize.height.rounded(.up), 120), Self.maxHeight)
        let current = window.contentLayoutRect.height
        guard abs(height - current) >= 1 else { return }
        var frame = window.frame
        frame.size.height += height - current
        frame.origin.y -= height - current // 위쪽 가장자리를 고정한다
        let animate = animated && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animate)
    }

    /// 개발용 렌더링: 이 탭 내용이 창에서 차지할 크기
    static func contentSize(for model: SettingsModel) -> CGSize {
        let view = NSHostingView(rootView: SettingsView(model: model))
        view.layoutSubtreeIfNeeded()
        return CGSize(width: width, height: min(view.fittingSize.height.rounded(.up), maxHeight))
    }

    // MARK: NSToolbarDelegate

    private var tabIdentifiers: [NSToolbarItem.Identifier] { SettingsTab.allCases.map { .init($0.rawValue) } }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabIdentifiers }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabIdentifiers }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabIdentifiers }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    @objc private func selectTab(_ sender: NSToolbarItem) {
        if let tab = SettingsTab(rawValue: sender.itemIdentifier.rawValue) { model.tab = tab }
    }
}
