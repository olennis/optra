import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var shortcuts: [HotKeySlot: Shortcut] = Dictionary(uniqueKeysWithValues: HotKeySlot.allCases.map { ($0, Shortcut.load($0)) })
    @Published var recordingSlot: HotKeySlot?
    /// 단축키마다의 오류 (등록 실패·중복·수정 키 없음). 실행할 때 실패한 단축키는 각 행에 따로 표시한다.
    @Published var shortcutErrors: [HotKeySlot: String] = [:]
    /// 기능별 켜기/끄기 (창 전환·클릭 힌트·키보드 스크롤)
    @Published private(set) var featureEnabled: [Feature: Bool] = Dictionary(uniqueKeysWithValues: Feature.allCases.map { ($0, $0.isEnabled()) })
    /// 지금 보이는 설정 탭. 마지막으로 본 탭을 기억한다.
    @Published var tab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: Preferences.settingsTab) ?? "") ?? .general {
        didSet {
            // 녹화 중에 탭을 옮기면 취소하고 해제해 둔 단축키를 되살린다. (탭 기억은 설정 창이 저장한다)
            if tab != oldValue { stopRecording() }
        }
    }
    @Published var accessibilityGranted = AXIsProcessTrusted()
    @Published var screenCaptureGranted = CGPreflightScreenCaptureAccess()
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
    /// 권한이 없어 방금 실행하지 못한 기능. 설정 창 맨 위 배너에 이름을 띄운다.
    @Published var blockedFeature: HotKeySlot?
    /// 화면 녹화 허용 창을 열었는지. 허용 여부가 이 프로세스에 늦게 반영될 수 있어 [다시 실행] 을 미리 보여 준다.
    @Published var requestedScreenCapture = false
    /// 실행할 때의 화면 녹화 권한. 실행 중에 허용하면 다시 실행해야 적용된다.
    let launchedWithScreenCapture = CGPreflightScreenCaptureAccess()

    var needsRelaunchForScreenCapture: Bool {
        !launchedWithScreenCapture && (screenCaptureGranted || requestedScreenCapture)
    }

    var onTryIt: (() -> Void)?
    /// 일반 탭 [시작 안내 다시 보기]
    var onShowWelcome: (() -> Void)?

    private var timer: Timer?
    private var monitor: Any?

    // MARK: 권한

    /// 시스템 설정에서 권한을 바꾸면 바로 반영되도록 창이 떠 있는 동안 주기적으로 확인한다.
    func startPolling() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
        stopRecording()
        blockedFeature = nil
    }

    private func refresh() {
        let ax = AXIsProcessTrusted()
        if ax != accessibilityGranted { accessibilityGranted = ax }
        if ax, blockedFeature != nil { blockedFeature = nil }
        let screen = CGPreflightScreenCaptureAccess()
        if screen != screenCaptureGranted { screenCaptureGranted = screen }
    }

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options) // 목록에 Optra 를 등록시킨다
        openPrivacyPane("Privacy_Accessibility")
    }

    func requestScreenCapture() {
        requestedScreenCapture = true
        CGRequestScreenCaptureAccess()
        openPrivacyPane("Privacy_ScreenCapture")
    }

    /// 설치된 앱 번들로 실행 중일 때만 다시 실행할 수 있다 (`swift run` 등은 제외).
    var canRelaunch: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// 이 프로세스가 끝나기를 기다렸다가 같은 앱 번들을 다시 연다.
    /// 새 인스턴스를 먼저 띄우면 전역 단축키를 아직 쥐고 있는 이 프로세스와 충돌하므로 종료 후에 연다.
    func relaunch() {
        guard canRelaunch else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$2\"",
                             "sh", String(getpid()), Bundle.main.bundlePath]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            relaunchError = L10n.format("Could not relaunch: %@", error.localizedDescription)
        }
    }

    @Published var relaunchError: String?

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 단축키 녹화

    func toggleRecording(_ slot: HotKeySlot) {
        let wasRecording = recordingSlot == slot
        stopRecording()
        if !wasRecording { startRecording(slot) }
    }

    /// 지금 켜져 있는 기능의 단축키
    var activeSlots: Set<HotKeySlot> { Set(FeaturePolicy.activeSlots(enabled: enabledFeatures)) }
    var enabledFeatures: Set<Feature> { Set(Feature.allCases.filter { featureEnabled[$0] == true }) }
    func isActive(_ slot: HotKeySlot) -> Bool { activeSlots.contains(slot) }

    private func startRecording(_ slot: HotKeySlot) {
        recordingSlot = slot
        shortcutErrors[slot] = nil
        HotKeySlot.allCases.forEach(HotKeyCenter.shared.unregister) // 기존 단축키도 다시 지정할 수 있게 잠시 해제
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recordingSlot == slot else { return event }
            if event.keyCode == 53 { // esc
                self.stopRecording()
                return nil
            }
            let candidate = Shortcut(event: event)
            let hasStrongModifier = !event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            let isFunctionKey = KeyNames.name(for: candidate.keyCode).hasPrefix("F") && KeyNames.name(for: candidate.keyCode).count > 1
            guard hasStrongModifier || isFunctionKey else {
                self.shortcutErrors[slot] = L10n.text("Include at least one modifier: ⌘, ⌥, or ⌃.")
                return nil
            }
            // 켜진 기능끼리만 겹치는지 본다 (꺼진 기능의 단축키는 비어 있는 것으로 친다).
            if FeaturePolicy.duplicate(of: candidate, for: slot, in: self.shortcuts, active: self.activeSlots) != nil {
                self.shortcutErrors[slot] = L10n.format("%@ is already assigned to another Optra feature.", candidate.display)
            } else if HotKeyCenter.shared.register(candidate, for: slot) {
                candidate.save(slot)
                self.shortcuts[slot] = candidate
                self.shortcutErrors[slot] = nil
            } else {
                self.shortcutErrors[slot] = L10n.format("%@ is in use elsewhere and could not be registered.", candidate.display)
            }
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        guard recordingSlot != nil || monitor != nil else { return }
        recordingSlot = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        // 녹화 동안 해제해 둔 단축키를 되살린다 (꺼진 기능은 빼고)
        for slot in activeSlots { HotKeyCenter.shared.register(shortcut(slot), for: slot) }
    }

    func resetShortcut(_ slot: HotKeySlot) {
        stopRecording()
        shortcuts[slot] = slot.defaultShortcut
        slot.defaultShortcut.save(slot)
        shortcutErrors[slot] = nil
        if isActive(slot), !HotKeyCenter.shared.register(slot.defaultShortcut, for: slot) {
            shortcutErrors[slot] = L10n.format("%@ is in use elsewhere and could not be registered.", slot.defaultShortcut.display)
        }
    }

    func resetAllShortcuts() {
        HotKeySlot.allCases.forEach(resetShortcut)
    }

    /// ⌘·⌃ 없이 ⌥ 로 새로 지정한 단축키가 이 키보드 배열의 문자 입력과 겹치면 안내 문구. 기본값은 탭 푸터에서 한 번만 안내한다.
    func conflictWarning(_ slot: HotKeySlot) -> String? {
        let shortcut = shortcut(slot)
        guard shortcut != slot.defaultShortcut, let conflict = ShortcutConflict.check(shortcut) else { return nil }
        return conflict.message(for: shortcut)
    }

    // MARK: 기능 켜기/끄기

    /// 끄면 그 기능의 단축키 점유를 풀고(저장된 값은 그대로), 다시 켜면 같은 단축키로 등록한다.
    /// 다시 켤 때 등록하지 못하면 꺼진 상태로 되돌리고 그 이유를 단축키 행에 보여 준다.
    func setFeature(_ feature: Feature, enabled: Bool) {
        stopRecording()
        if enabled {
            var active = activeSlots
            active.formUnion(feature.slots)
            var registered: [HotKeySlot] = []
            for slot in feature.slots {
                let shortcut = shortcut(slot)
                if FeaturePolicy.duplicate(of: shortcut, for: slot, in: shortcuts, active: active) != nil {
                    shortcutErrors[slot] = L10n.format("%@ is already assigned to another Optra feature.", shortcut.display)
                } else if HotKeyCenter.shared.register(shortcut, for: slot) {
                    registered.append(slot)
                    shortcutErrors[slot] = nil
                    continue
                } else {
                    shortcutErrors[slot] = L10n.format("%@ is in use elsewhere and could not be registered.", shortcut.display)
                }
                registered.forEach(HotKeyCenter.shared.unregister)
                featureEnabled[feature] = false
                Log.app.notice("feature \(feature.rawValue, privacy: .public) could not be turned on")
                return
            }
        } else {
            feature.slots.forEach(HotKeyCenter.shared.unregister)
            feature.slots.forEach { shortcutErrors[$0] = nil }
        }
        UserDefaults.standard.set(enabled, forKey: feature.defaultsKey)
        featureEnabled[feature] = enabled
        Log.app.info("feature \(feature.rawValue, privacy: .public) enabled=\(enabled)")
    }

    func shortcut(_ slot: HotKeySlot) -> Shortcut { shortcuts[slot] ?? slot.defaultShortcut }

    // MARK: 로그인 항목

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = L10n.format("Could not change login item: %@", error.localizedDescription)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

enum SettingsTab: String, CaseIterable {
    case general, shortcuts, permissions, guide

    var title: String {
        switch self {
        case .general: L10n.text("General")
        case .shortcuts: L10n.text("Shortcuts")
        case .permissions: L10n.text("Permissions")
        case .guide: L10n.text("Key Guide")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .permissions: "lock.shield"
        case .guide: "questionmark.key.filled"
        }
    }
}

/// 설정 창 내용. 탭(툴바)은 SettingsWindowController 가 시스템 툴바로 그리고, 여기서는 고른 탭의 내용만 보여 준다.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Group {
            switch model.tab {
            case .general: GeneralSettings(model: model)
            case .shortcuts: ShortcutSettings(model: model)
            case .permissions: PermissionSettings(model: model)
            case .guide: KeyGuideSettings(model: model)
            }
        }
        .formStyle(.grouped)
        .frame(width: SettingsWindowController.width)
    }
}

// MARK: - 일반

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(Preferences.includeMinimized) private var includeMinimized = true
    @AppStorage(Preferences.includeOtherSpaces) private var includeOtherSpaces = false
    @AppStorage(Preferences.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(Preferences.fixedAppLetters) private var fixedAppLetters = false
    @AppStorage(Preferences.blockDesktopGestures) private var blockDesktopGestures = true
    @AppStorage(Preferences.hintSize) private var hintSize = HintSize.defaultValue.rawValue

    var body: some View {
        Form {
            Section {
                header
                if model.enabledFeatures.isEmpty {
                    Label(L10n.text("All features are turned off. Turn them on in Shortcuts."), systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin)) {
                    Text(L10n.text("Launch at login"))
                    if let error = model.loginError { Text(error) }
                }
                Toggle(isOn: $showMenuBarIcon) {
                    Text(L10n.text("Show icon in menu bar"))
                    if !showMenuBarIcon {
                        Text(L10n.text("Optra keeps running. To open Settings, launch Optra again from Spotlight."))
                    }
                }
            }
            Section(L10n.text("Window Switcher")) {
                Toggle(isOn: $includeOtherSpaces) {
                    Text(L10n.text("Include windows on other desktops"))
                    Text(L10n.text("Windows on other desktops appear as they last looked, or as app icons."))
                }
                Toggle(L10n.text("Include minimized and hidden windows"), isOn: $includeMinimized)
                Toggle(isOn: $fixedAppLetters) {
                    Text(L10n.text("Use the same letter for each app"))
                    Text(L10n.text("Each app keeps its letter, starting with the first letter of its name."))
                }
                Toggle(isOn: $blockDesktopGestures) {
                    Text(L10n.text("Block desktop swipes in the switcher"))
                    Text(L10n.text("While the window switcher is open, swiping left or right on the trackpad doesn't move to another desktop. Uses Accessibility permission to watch trackpad gestures only, not keys or the pointer."))
                }
            }
            .disabled(model.featureEnabled[.switcher] != true)
            Section(L10n.text("Click Hints")) {
                Picker(selection: Binding(get: { HintSize(stored: hintSize) }, set: { hintSize = $0.rawValue })) {
                    ForEach(HintSize.allCases, id: \.self) { size in Text(size.title).tag(size) }
                } label: {
                    Text(L10n.text("Hint size"))
                    Text(L10n.text("Size of the letters shown on buttons and links."))
                }
                .pickerStyle(.segmented)
            }
            .disabled(model.featureEnabled[.hints] != true)
            Section {
                HStack {
                    Button(L10n.text("Show Welcome Again")) { model.onShowWelcome?() }
                    Spacer()
                }
            }
            // 되돌릴 수 없는 종료는 무해한 버튼과 떨어뜨려 맨 끝 섹션에 둔다 (확인 대화상자는 넣지 않는다).
            Section {
                HStack {
                    Spacer()
                    Button(L10n.text("Quit Optra"), role: .destructive) { NSApp.terminate(nil) }
                }
            } footer: {
                Text(L10n.text("Quitting turns off all Optra shortcuts until you open Optra again."))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("Optra")
                    .font(.title2.weight(.semibold))
                Text(L10n.text("Switch windows, click, and scroll — all from the keyboard"))
                    .foregroundStyle(.secondary)
                Text(AppVersion.current.map { L10n.format("Version %@", $0) } ?? L10n.text("Development build"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 단축키

private struct ShortcutSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(Feature.switcher.title) {
                featureToggle(.switcher)
                shortcutRow(.switcher, key: "r")
                shortcutRow(.nextDisplay, key: "s")
            }
            Section(Feature.hints.title) {
                featureToggle(.hints)
                shortcutRow(.hints, key: "e")
            }
            Section(Feature.scroll.title) {
                featureToggle(.scroll)
                shortcutRow(.scroll, key: "d")
            }
            Section {
                shortcutRow(.previousDesktop, key: "[")
                shortcutRow(.nextDesktop, key: "]")
            } header: {
                Text(L10n.text("Desktops"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Click a shortcut, or press the ⌘ key shown under its name, then type a new shortcut."))
                    Text(L10n.text("Shortcuts of features that are turned off are free for other apps to use."))
                    Text(L10n.text("⌥ + letter shortcuts can overlap with typing special characters such as ƒ or ∆."))
                    Text(L10n.text("If your terminal uses ⌥ as Meta, Optra takes ⌥F and ⌥J (word movement) first."))
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button(L10n.text("Restore All Defaults"), action: model.resetAllShortcuts)
                }
            }
        }
    }

    private func featureToggle(_ feature: Feature) -> some View {
        Toggle(L10n.text("Enabled"), isOn: Binding(get: { model.featureEnabled[feature] == true },
                                                     set: { model.setFeature(feature, enabled: $0) }))
    }

    @ViewBuilder
    private func shortcutRow(_ slot: HotKeySlot, key: Character) -> some View {
        let recording = model.recordingSlot == slot
        LabeledContent {
            HStack(spacing: 8) {
                Button {
                    model.toggleRecording(slot)
                } label: {
                    if recording {
                        Text(L10n.text("Press a new shortcut…"))
                    } else {
                        HStack(spacing: 3) {
                            ForEach(model.shortcut(slot).keySymbols, id: \.self) { KeyCap($0) }
                        }
                    }
                }
                .keyboardShortcut(KeyEquivalent(key), modifiers: .command)
                if model.shortcut(slot) != slot.defaultShortcut {
                    Button(L10n.text("Reset")) { model.resetShortcut(slot) }
                }
            }
        } label: {
            Text(slot.title)
            // 녹화 키를 각 행에 바로 보여 준다 (각주의 나열 대신, D-07)
            Text(recording ? L10n.text("esc to cancel") : L10n.format("⌘%@ to change", String(key).uppercased()))
        }
        .disabled(!model.isActive(slot))
        if let error = model.shortcutErrors[slot] {
            // 오류: 진하게 (채운 아이콘, 본문 크기)
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
        } else if model.isActive(slot), let warning = model.conflictWarning(slot) {
            // 안내: 보조색 작은 글씨 (빈 아이콘)
            Label {
                Text(warning).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            .font(.caption)
        }
    }
}

// MARK: - 권한

private struct PermissionSettings: View {
    @ObservedObject var model: SettingsModel
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            if !model.accessibilityGranted {
                Section {
                    Label(accessibilityBanner, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }
            Section {
                PermissionRow(
                    title: L10n.text("Accessibility"),
                    detail: L10n.text("Required for click hints, keyboard scroll, and switching desktops. The window switcher also needs it to show windows on other desktops, minimized windows, and window titles, and to hold back desktop swipes while it is open."),
                    granted: model.accessibilityGranted,
                    shortcutKey: "1",
                    emphasized: model.blockedFeature != nil,
                    focused: $focused,
                    action: model.requestAccessibility
                )
                PermissionRow(
                    title: L10n.text("Screen & System Audio Recording"),
                    detail: L10n.text("Required for window previews. Without it, app icons are shown. Relaunch Optra after granting permission."),
                    granted: model.screenCaptureGranted,
                    shortcutKey: "2",
                    action: model.requestScreenCapture,
                    relaunch: relaunchAction
                )
                if let error = model.relaunchError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } footer: {
                Text(L10n.text("Enable Optra in System Settings. Screen contents never leave this Mac."))
            }
            if model.accessibilityGranted, model.screenCaptureGranted, !model.needsRelaunchForScreenCapture {
                Section {
                    LabeledContent {
                        if model.featureEnabled[.switcher] == true {
                            Button(L10n.text("Try Window Switcher")) { model.onTryIt?() }
                        }
                    } label: {
                        Label {
                            Text(L10n.text("All permissions are allowed."))
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }
        }
        .onAppear { if model.blockedFeature != nil { focused = true } }
        .onChange(of: model.blockedFeature) { _, blocked in if blocked != nil { focused = true } }
    }

    /// 화면 녹화를 허용(또는 요청)했지만 아직 이 프로세스에 적용되지 않았을 때만 [다시 실행]
    private var relaunchAction: (() -> Void)? {
        guard model.needsRelaunchForScreenCapture, model.canRelaunch else { return nil }
        let model = model
        return { model.relaunch() }
    }

    /// 손쉬운 사용 권한이 없을 때 권한 탭 맨 위에 띄우는 이유. 방금 막힌 기능이 있으면 그 이름을 앞세운다.
    private var accessibilityBanner: String {
        if let slot = model.blockedFeature {
            return L10n.format("“%@” needs Accessibility permission. Allow Optra under Permissions below (⌘1).", slot.title)
        }
        return L10n.text("Without Accessibility permission, click hints, keyboard scroll, and desktop switching don't work, and the window switcher shows only windows on the current screen. Allow it under Permissions below (⌘1).")
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let shortcutKey: Character
    /// 권한이 없어 막힌 기능 때문에 열렸으면 이 행의 버튼을 강조하고 키보드 초점을 준다
    var emphasized = false
    var focused: FocusState<Bool>.Binding? = nil
    let action: () -> Void
    /// 허용한 뒤 다시 실행해야 적용되는 권한이면 [다시 실행] 버튼 (⌘3)
    var relaunch: (() -> Void)? = nil

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if granted, relaunch == nil {
                    Text(L10n.text("Allowed"))
                        .foregroundStyle(.secondary)
                } else if !granted {
                    openButton
                }
                if let relaunch {
                    Button(L10n.text("Relaunch  ⌘3"), action: relaunch)
                        .keyboardShortcut("3", modifiers: .command)
                }
            }
        } label: {
            Label {
                Text(title)
                Text(detail)
            } icon: {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(granted ? .green : .orange)
                    .symbolRenderingMode(.hierarchical)
            }
        }
    }

    @ViewBuilder
    private var openButton: some View {
        let button = Button(L10n.format("Open Settings  ⌘%@", String(shortcutKey)), action: action)
            .keyboardShortcut(KeyEquivalent(shortcutKey), modifiers: .command)
        if emphasized, let focused {
            button.buttonStyle(.borderedProminent).focused(focused)
        } else {
            button
        }
    }
}

// MARK: - 키 안내 (읽기 전용)

private struct KeyGuideSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                usageRow(model.shortcut(.switcher).keySymbols, L10n.text("Open · when open, select the next window"))
                usageRow(KeyRange.letters, L10n.text("Press the letter on a preview to switch to that window (0 – 9 too when there are more than 26 windows)"))
                usageRow(["←", "↑", "↓", "→"], L10n.text("Move selection (also Tab / ⇧Tab)"))
                usageRow(["Space"], L10n.text("Switch to selected window (also ↩)"))
                usageRow(["/"], L10n.text("Search by app or window title (↩ to select while searching)"))
                usageRow(["`"], L10n.text("Show windows on the next display (⇧` for the previous one)"))
                usageRow(["esc"], L10n.text("Close"))
            } header: {
                Text(L10n.text("Window Switcher"))
            } footer: {
                Text(L10n.text("With “Use the same letter for each app” on in General, each app keeps its letter. A letter with a dashed border is standing in because another app already has that letter."))
            }
            .disabled(model.featureEnabled[.switcher] != true)

            Section {
                usageRow(model.shortcut(.hints).keySymbols, L10n.text("Label buttons, links, and text fields in the current window"))
                usageRow(KeyRange.letters, L10n.text("Type the label to click that spot"))
                usageRow(["⇧"], L10n.text("Hold ⇧ with the last letter to right-click"))
                usageRow(["⌘"], L10n.text("Hold ⌘ with the last letter to ⌘-click (e.g. open in a new tab)"))
                usageRow(["⌫"], L10n.text("Delete one letter"))
                usageRow(["esc"], L10n.text("Cancel"))
            } header: {
                Text(L10n.text("Click Hints"))
            } footer: {
                Text(L10n.text("Requires Accessibility permission. In apps such as Chrome, press the shortcut again if some web page elements are missing on the first try."))
            }
            .disabled(model.featureEnabled[.hints] != true)

            Section {
                usageRow(model.shortcut(.scroll).keySymbols, L10n.text("Toggle scroll mode"))
                usageRow(["J", "K"], L10n.text("Scroll down / up (also ↓ ↑; hold to keep scrolling)"))
                usageRow(["D", "U"], L10n.text("Half page down / up (Space scrolls a full page down)"))
                usageRow(["G", "G"], L10n.text("Go to top"))
                usageRow(["⇧", "G"], L10n.text("Go to bottom"))
                usageRow(["H", "L"], L10n.text("Scroll left / right"))
                usageRow(["⇥"], L10n.text("Switch scroll area (e.g. sidebar ↔ content)"))
                usageRow(["esc"], L10n.text("Exit"))
            } header: {
                Text(L10n.text("Keyboard Scroll"))
            } footer: {
                Text(L10n.text("The pointer moves to the center of the scroll area."))
            }
            .disabled(model.featureEnabled[.scroll] != true)
        }
    }

    private func usageRow(_ keys: [String], _ text: String) -> some View {
        LabeledContent {
            HStack(spacing: 3) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    if key == KeyRange.dash { Text(key).foregroundStyle(.secondary) } else { KeyCap(key) }
                }
            }
        } label: {
            Text(text)
        }
    }
}
