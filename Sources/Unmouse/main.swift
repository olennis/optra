import AppKit

let app = NSApplication.shared

MainActor.assumeIsolated {
    #if DEBUG
    // 개발용 명령(--snapshot, --demo, --dump-hints, --test-desktop, --dump-wallpaper, --log-gestures 등)은 디버그 빌드에만 들어간다.
    if DevCommands.run(app) { return }
    #endif
    // AppDelegate 가 만들 때 설정 모델이 기본값(기능 켜짐 등)을 읽으므로 그보다 먼저 등록한다.
    Preferences.registerDefaults()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
