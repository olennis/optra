import AppKit
import SwiftUI

// 실패·상태 피드백: 화면 하단의 짧은 토스트, VoiceOver 안내, 메뉴 막대 경고 배지.
// 정보 수준으로만 알린다. 꺼 둔 기능·데스크탑 끝·권한 없음(설정 창이 따로 열린다)에는 토스트를 띄우지 않는다.

// MARK: - 토스트 판단 (순수 로직, 단위 테스트 대상)

enum ToastLevel: Equatable {
    case info, warning

    /// 따로 정하지 않았을 때 보이는 시간
    var defaultDuration: TimeInterval {
        switch self {
        case .info: 1.6
        case .warning: 2.5
        }
    }
}

struct ToastMessage: Equatable {
    let text: String
    var level: ToastLevel = .info
    /// 앞에 붙는 SF Symbol. spinner 면 무시한다.
    var symbol: String?
    /// 진행 중 표시(스피너). 직접 dismiss 할 때까지 남는다 (최대 maxPersistent).
    var spinner = false
    /// nil 이면 단계별 기본 시간
    var customDuration: TimeInterval?

    var duration: TimeInterval { spinner ? ToastPolicy.maxPersistent : customDuration ?? level.defaultDuration }

    // 문구 목록 (consult 확정본)
    static var scanning: ToastMessage {
        ToastMessage(text: L10n.text("Finding places to click…"), spinner: true)
    }
    static var noClickable: ToastMessage {
        ToastMessage(text: L10n.text("No clickable elements found"), symbol: "cursorarrow.slash", customDuration: 1.5)
    }
    static var noScrollWindow: ToastMessage {
        ToastMessage(text: L10n.text("No window to scroll"), symbol: "scroll", customDuration: 1.5)
    }
    static var closeSwitcherFirst: ToastMessage {
        ToastMessage(text: L10n.text("Close the window switcher first, then press again (esc)"), symbol: "rectangle.3.group",
                     customDuration: 2)
    }
    /// 권한이 이미 있는 새 사용자에게 처음 한 번: 실제로 설정된 단축키를 보여 준다.
    static func ready(_ shortcuts: [(Feature, Shortcut)]) -> ToastMessage {
        let parts = shortcuts.map { feature, shortcut in "\(shortcut.display) \(feature.shortTitle)" }
        let text = parts.isEmpty ? L10n.text("Unmouse is running.")
                                 : L10n.format("Unmouse is ready — %@", parts.joined(separator: " · "))
        return ToastMessage(text: text, symbol: "keyboard", customDuration: 4)
    }
}

enum ToastPolicy {
    static let height: CGFloat = 40
    static let maxWidth: CGFloat = 420
    /// 화면 아래(Dock 을 뺀 영역) 가장자리에서 띄우는 거리
    static let bottomOffset: CGFloat = 80
    static let fade: TimeInterval = 0.2
    /// 스피너 토스트가 끝 신호를 놓쳐도 이보다 오래 남지 않는다
    static let maxPersistent: TimeInterval = 10

    enum Action: Equatable {
        /// 새 토스트로 바꾼다 (한 번에 하나)
        case replace
        /// 같은 내용이 이미 떠 있다: 시간만 늘린다
        case extend
    }

    static func action(current: ToastMessage?, incoming: ToastMessage) -> Action {
        current == incoming ? .extend : .replace
    }

    /// AppKit 좌표(왼쪽 아래 원점)에서 토스트 창 자리: visibleFrame 아래에서 80pt 위, 가운데, 폭은 최대 420.
    static func frame(contentWidth: CGFloat, in visibleFrame: CGRect) -> CGRect {
        let width = min(max(contentWidth, height), maxWidth)
        return CGRect(x: (visibleFrame.midX - width / 2).rounded(), y: visibleFrame.minY + bottomOffset,
                      width: width, height: height)
    }

    /// VoiceOver 안내 우선순위: 정보는 보통, 경고는 높음
    static func announcementPriority(_ level: ToastLevel) -> NSAccessibilityPriorityLevel {
        level == .warning ? .high : .medium
    }
}

// MARK: - VoiceOver 안내

enum Announcer {
    static func announce(_ text: String, priority: NSAccessibilityPriorityLevel = .medium) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}

// MARK: - 토스트 창

@MainActor
final class ToastModel: ObservableObject {
    @Published var message: ToastMessage?
}

@MainActor
final class ToastCenter {
    static let shared = ToastCenter()

    private let model = ToastModel()
    private var panel: NSPanel?
    private var hosting: NSHostingView<ToastView>?
    private var hideWork: DispatchWorkItem?
    private(set) var current: ToastMessage?

    /// 띄운다. 같은 내용이 떠 있으면 시간만 늘리고, 다른 것이 떠 있으면 바로 바꾼다.
    func show(_ message: ToastMessage, on screen: NSScreen? = nil) {
        let action = ToastPolicy.action(current: current, incoming: message)
        current = message
        if action == .replace {
            let panel = self.panel ?? makePanel()
            self.panel = panel
            model.message = message
            hosting?.layoutSubtreeIfNeeded()
            let width = hosting?.fittingSize.width ?? ToastPolicy.maxWidth
            let target = screen ?? NSScreen.main ?? NSScreen.screens.first
            if let visible = target?.visibleFrame {
                panel.setFrame(ToastPolicy.frame(contentWidth: width, in: visible), display: true)
            }
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
            }
            // 움직임 없이 투명도만 바꾼다 (동작 줄이기 설정에서도 같은 모습)
            NSAnimationContext.runAnimationGroup { $0.duration = ToastPolicy.fade; panel.animator().alphaValue = 1 }
            Announcer.announce(message.text, priority: ToastPolicy.announcementPriority(message.level))
        }
        scheduleHide(after: message.duration)
    }

    /// 이 토스트가 아직 떠 있으면 내린다 (스피너를 끝낼 때). 다른 토스트로 바뀌었으면 그대로 둔다.
    func dismiss(_ message: ToastMessage) {
        guard current == message else { return }
        hide()
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hide() {
        hideWork?.cancel()
        hideWork = nil
        current = nil
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = ToastPolicy.fade; panel.animator().alphaValue = 0 }) { [weak self] in
            MainActor.assumeIsolated {
                // 그사이 새 토스트가 떴으면 내리지 않는다
                guard let self, self.current == nil else { return }
                panel.orderOut(nil)
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: ToastPolicy.maxWidth, height: ToastPolicy.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // 클릭 힌트·스크롤 오버레이(.popUpMenu)보다 위
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true // 마우스는 아래 창으로 지나간다
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let hosting = NSHostingView(rootView: ToastView(model: model))
        hosting.sizingOptions = []
        panel.contentView = hosting
        self.hosting = hosting
        return panel
    }
}

struct ToastView: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        if let message = model.message {
            ToastContent(message: message)
                .frame(maxWidth: ToastPolicy.maxWidth, maxHeight: .infinity)
        }
    }
}

/// 토스트 한 장. 브랜드 색은 쓰지 않고 의미 색(경고 노랑)만 쓴다.
struct ToastContent: View {
    let message: ToastMessage

    var body: some View {
        HStack(spacing: 8) {
            if message.spinner {
                ProgressView().controlSize(.small)
            } else if let symbol = message.symbol {
                Image(systemName: message.level == .warning ? "exclamationmark.triangle.fill" : symbol)
                    .foregroundStyle(message.level == .warning ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
            }
            Text(message.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .frame(height: ToastPolicy.height)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 메뉴 막대 경고 배지

enum StatusAlert: Equatable {
    /// 켜 둔 기능이 손쉬운 사용 권한 없이 동작하지 않는다
    case accessibility
    /// 켜 둔 기능의 단축키를 등록하지 못했다
    case shortcuts

    /// 권한 문제를 먼저 알린다. 데스크탑 이동은 누르는 순간 이유와 함께 설정이 열리므로 배지 대상이 아니다.
    static func current(trusted: Bool, enabled: Set<Feature>, unregistered: Set<HotKeySlot>) -> StatusAlert? {
        if FeaturePolicy.shouldPromptForAccessibility(trusted: trusted, enabled: enabled) { return .accessibility }
        let featureSlots = Set(FeaturePolicy.activeSlots(enabled: enabled).filter { $0.feature != nil })
        if !unregistered.isDisjoint(with: featureSlots) { return .shortcuts }
        return nil
    }

    /// 메뉴 맨 위에 보이는 이유
    var reason: String {
        switch self {
        case .accessibility: L10n.text("Click hints and keyboard scroll need Accessibility permission.")
        case .shortcuts: L10n.text("Some shortcuts could not be registered.")
        }
    }

    var settingsTab: SettingsTab { self == .accessibility ? .permissions : .shortcuts }

    /// 메뉴 막대 아이콘의 접근성 설명
    var iconDescription: String {
        switch self {
        case .accessibility: L10n.text("Unmouse – Permission needed")
        case .shortcuts: L10n.text("Unmouse – Shortcut problem")
        }
    }
}

enum StatusIcon {
    static let symbol = "rectangle.3.group"

    /// 메뉴 막대 아이콘. alert 면 오른쪽 위에 "!" 배지를 합성한 템플릿 이미지 (밝은·어두운 메뉴 막대 모두 시스템이 칠한다).
    static func image(alert: StatusAlert?) -> NSImage? {
        let description = alert?.iconDescription ?? "Unmouse"
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: description) else { return nil }
        guard alert != nil else { return base }
        let size = base.size
        let badge = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            let diameter = min(rect.width, rect.height) * 0.62
            let circle = CGRect(x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter)
            guard let context = NSGraphicsContext.current else { return true }
            // 배지 둘레를 비워 아이콘과 겹친 선이 보이지 않게 한다
            context.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: circle.insetBy(dx: -1.5, dy: -1.5)).fill()
            context.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: circle).fill()
            // "!" 를 뚫어 낸다
            let config = NSImage.SymbolConfiguration(pointSize: diameter * 0.72, weight: .black)
            if let mark = NSImage(systemSymbolName: "exclamationmark", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let markRect = CGRect(x: circle.midX - mark.size.width / 2, y: circle.midY - mark.size.height / 2,
                                      width: mark.size.width, height: mark.size.height)
                mark.draw(in: markRect, from: .zero, operation: .destinationOut, fraction: 1)
            }
            return true
        }
        badge.isTemplate = true
        badge.accessibilityDescription = description
        return badge
    }
}
