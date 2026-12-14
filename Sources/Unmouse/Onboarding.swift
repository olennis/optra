import AppKit
import SwiftUI

// 첫 실행 안내.
// - onboardingSeen 이 없을 때만 판단한다. 저장된 설정이 있으면 이전 버전을 쓰던 사람으로 보고 띄우지 않는다 (기록만).
// - 손쉬운 사용 권한이 이미 있으면 창 없이 실제 단축키를 담은 토스트 한 번 (4초).
// - 권한이 없으면 작은 창 한 장: 기능 세 줄, 권한 이유 한 문장, [손쉬운 사용 허용] → 설정의 권한 탭.
//   허용되면 그 버튼이 [⌥Tab 눌러 보기]로 바뀐다. 권한 설명 전문·다시 실행·단축키 변경은 설정에 두고 여기엔 넣지 않는다.
// - 어떤 방식으로 닫든 onboardingSeen 을 기록한다. 설정 > 일반 > [시작 안내 다시 보기] 로 다시 볼 수 있다.

enum OnboardingDecision: Equatable {
    /// 이미 봤다
    case none
    /// 기존 사용자: 띄우지 않고 봤다고만 기록한다
    case markOnly
    /// 권한이 있는 새 사용자: 토스트 한 번
    case toast
    /// 권한이 없는 새 사용자: 안내 창
    case window
}

enum OnboardingPolicy {
    /// 이 중 하나라도 저장돼 있으면 이전에 Unmouse 를 실행한 적이 있다.
    /// lastLaunchStatus 는 이전 버전도 실행할 때마다 기록했다. NSStatusItem… 은 메뉴 막대 아이콘 위치를 AppKit 이 저장한 것.
    static var existingUserKeys: Set<String> {
        var keys: Set<String> = [Preferences.includeMinimized, Preferences.includeOtherSpaces, Preferences.showMenuBarIcon,
                                 Preferences.settingsTab, Preferences.fixedAppLetters, Preferences.blockDesktopGestures,
                                 AppLetterStore.key, "lastLaunchStatus"]
        keys.formUnion(HotKeySlot.allCases.map(\.defaultsKey))
        keys.formUnion(Feature.allCases.map(\.defaultsKey))
        return keys
    }

    /// saved: 사용자 설정 파일에 실제로 저장된 값 (등록 기본값은 빼고). 실행 직후, 아무것도 쓰기 전에 판단한다.
    static func decide(saved: [String: Any], trusted: Bool) -> OnboardingDecision {
        if saved[Preferences.onboardingSeen] as? Bool == true { return .none }
        let known = existingUserKeys
        if saved.keys.contains(where: { known.contains($0) || $0.hasPrefix("NSStatusItem") }) { return .markOnly }
        return trusted ? .toast : .window
    }

    /// 이 앱이 쓰는 설정 파일에 저장된 값 (등록 기본값·인자 제외)
    static func savedValues(_ defaults: UserDefaults = .standard) -> [String: Any] {
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        return defaults.persistentDomain(forName: domain) ?? [:]
    }

    static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: Preferences.onboardingSeen)
    }
}

// MARK: - 창

@MainActor
final class OnboardingModel: ObservableObject {
    @Published var accessibilityGranted = AXIsProcessTrusted()
    @Published var screenCaptureGranted = CGPreflightScreenCaptureAccess()
    /// 기본은 꺼짐. 사용자가 직접 체크했을 때만 창을 닫을 때 로그인 항목에 넣는다.
    @Published var launchAtLogin = false
    let shortcuts: [Feature: Shortcut]
    let enabled: Set<Feature>

    var onAllow: () -> Void = {}
    var onTry: () -> Void = {}

    private var timer: Timer?

    init(shortcuts: [Feature: Shortcut] = Dictionary(uniqueKeysWithValues: Feature.allCases.map { ($0, Shortcut.load($0.slots[0])) }),
         enabled: Set<Feature> = Feature.enabled()) {
        self.shortcuts = shortcuts
        self.enabled = enabled
    }

    /// 창이 떠 있는 동안 권한 변화를 따라간다 (허용하면 버튼이 바뀐다).
    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let ax = AXIsProcessTrusted()
                if ax != self.accessibilityGranted { self.accessibilityGranted = ax }
                let screen = CGPreflightScreenCaptureAccess()
                if screen != self.screenCaptureGranted { self.screenCaptureGranted = screen }
            }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
}

private final class OnboardingWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) } // esc 로 닫는다
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 480

    let model: OnboardingModel
    let window: NSWindow
    /// 닫힐 때 (어떤 방식이든). 로그인 시 자동 실행 체크 여부를 넘긴다.
    var onClose: (_ launchAtLogin: Bool) -> Void = { _ in }

    init(model: OnboardingModel) {
        self.model = model
        let hosting = NSHostingView(rootView: OnboardingView(model: model))
        hosting.layoutSubtreeIfNeeded()
        let size = CGSize(width: Self.width, height: hosting.fittingSize.height.rounded(.up))
        window = OnboardingWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = L10n.text("Welcome to Unmouse")
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show() {
        model.startPolling()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window.close() }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
        onClose(model.launchAtLogin)
    }
}

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text("Welcome to Unmouse"))
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Switch windows, click, and scroll — all from the keyboard"))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(Feature.allCases.enumerated()), id: \.element) { index, feature in
                    if index > 0 { Divider() }
                    featureRow(feature)
                }
            }
            .padding(.horizontal, 12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !model.accessibilityGranted {
                Text(L10n.text("Unmouse uses Accessibility permission to find buttons and windows. Screen contents never leave this Mac."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(L10n.text("Launch at login"), isOn: $model.launchAtLogin)
                .toggleStyle(.checkbox)

            HStack {
                if !model.screenCaptureGranted {
                    // 보조 경로: 미리보기용 화면 녹화는 설정의 권한 탭에서 (다시 실행 안내도 그곳에 있다)
                    Button(L10n.text("Window previews: Screen Recording…"), action: model.onAllow)
                        .buttonStyle(.link)
                }
                Spacer()
                primaryButton
            }
        }
        .padding(24)
        .frame(width: OnboardingWindowController.width, alignment: .leading)
    }

    @ViewBuilder
    private var primaryButton: some View {
        if !model.accessibilityGranted {
            Button(L10n.text("Allow Accessibility"), action: model.onAllow)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        } else if model.enabled.contains(.switcher), let shortcut = model.shortcuts[.switcher] {
            Button(L10n.format("Press %@ to Try", shortcut.display), action: model.onTry)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        } else {
            Button(L10n.text("Done"), action: model.onTry)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func featureRow(_ feature: Feature) -> some View {
        HStack(spacing: 12) {
            Image(systemName: feature.symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title)
                Text(caption(feature))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.enabled.contains(feature), let shortcut = model.shortcuts[feature] {
                HStack(spacing: 3) { ForEach(shortcut.keySymbols, id: \.self) { KeyCap($0) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(shortcut.display)
            } else {
                Text(L10n.text("Off")).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    /// 권한 캡션: 지금 쓸 수 있는지만 짧게
    private func caption(_ feature: Feature) -> String {
        if model.accessibilityGranted { return L10n.text("Ready") }
        return feature.requiresAccessibility ? L10n.text("Needs Accessibility")
                                             : L10n.text("Works now; Accessibility adds other desktops")
    }
}
