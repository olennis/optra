#if DEBUG
import AppKit
import SwiftUI

/// 개발용 명령줄 모드. 디버그 빌드(`swift build`)에만 포함되고 릴리스 빌드(`swift build -c release`)에서는 빠진다.
/// 릴리스 앱이 손쉬운 사용·화면 녹화 권한을 다른 프로세스에 빌려주는 통로가 되지 않도록 하기 위함.
@MainActor
enum DevCommands {
    /// 개발용 인자가 있으면 처리하고 true. 일반 실행이면 false.
    static func run(_ app: NSApplication) -> Bool {
        if let index = CommandLine.arguments.firstIndex(of: "--settings-window"), CommandLine.arguments.count > index + 1 {
            // 개발용: 실제 설정 창(툴바 탭 포함)을 단축키 등록·앱 활성화 없이 띄워 탭마다 창 그림과 제목·높이를 남긴다.
            SettingsWindowCheck.run(app, directory: CommandLine.arguments[index + 1])
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--measure-idle"), CommandLine.arguments.count > index + 2 {
            // 개발용: 단축키·설정 창 없이 선택기의 백그라운드 준비 작업만 돌려 CPU·메모리·캡처 횟수를 잰다.
            //   Unmouse --measure-idle <초> <앱 전환 알림 간격 초, 0 이면 없음>
            let seconds = Double(CommandLine.arguments[index + 1]) ?? 60
            let switchInterval = Double(CommandLine.arguments[index + 2]) ?? 0
            IdleMeasure.run(app, seconds: seconds, switchInterval: switchInterval)
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > index + 1 {
            // 개발용: 화면에 띄우지 않고 UI 를 PNG 로 렌더링한다.  Unmouse --snapshot <디렉터리>
            Snapshot.run(outputDirectory: CommandLine.arguments[index + 1])
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--log-gestures") {
            // 개발용: 트랙패드 제스처 이벤트(종류 29·30)의 필드 값을 기록한다. 듣기만 하고 아무것도 막지 않는다.
            //   Unmouse --log-gestures [초, 기본 30]  → 세 손가락 좌우·위아래, 두 손가락 페이지 넘기기, 핀치를 해 보며 값 확인
            let seconds = CommandLine.arguments.count > index + 1 ? Double(CommandLine.arguments[index + 1]) ?? 30 : 30
            GestureLog.run(app, seconds: seconds)
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--demo-feedback"), CommandLine.arguments.count > index + 1 {
            // 개발용: 시작 안내 창·토스트·메뉴 막대 배지·앱별 고정 글자 선택기를 목업으로 그린다 (설정·권한 변경 없음).
            let directory = CommandLine.arguments[index + 1]
            Demo.renderFeedback(to: directory)
            Demo.run(outputDirectory: directory, fixedLetters: true)
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--demo"), CommandLine.arguments.count > index + 1 {
            // 개발용: 목업 윈도우로 README 용 예시 화면을 만든다.  Unmouse --demo <디렉터리>
            Demo.run(outputDirectory: CommandLine.arguments[index + 1])
            return true
        } else if let index = CommandLine.arguments.firstIndex(of: "--dump-hints"), CommandLine.arguments.count > index + 1 {
            // 개발용: 맨 앞 앱(또는 --bundle 로 지정한 앱)의 클릭 힌트를 계산해 기록한다.
            let directory = CommandLine.arguments[index + 1]
            var target = NSWorkspace.shared.frontmostApplication
            if let b = CommandLine.arguments.firstIndex(of: "--bundle"), CommandLine.arguments.count > b + 1 {
                target = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments[b + 1]).first
            }
            var lines = ["trusted=\(AXIsProcessTrusted()) app=\(target?.localizedName ?? "nil")"]
            if let target {
                let start = Date()
                let result = HintScanner.scan(app: target)
                lines.append("elapsed=\(Int(Date().timeIntervalSince(start) * 1000))ms targets=\(result.frames.count) window=\(String(describing: result.windowFrame))")
                let scroll = ScrollScanner.areas(app: target)
                lines.append("scrollAreas=\(scroll.areas)")
                let model = HintModel()
                let labels = HintScanner.labels(count: result.frames.count)
                let sorted = result.frames.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
                model.targets = zip(sorted, labels).enumerated().map { HintTarget(id: $0, frame: $1.0, clickPoint: .zero, label: $1.1) }
                for t in model.targets.prefix(40) { lines.append("\(t.label) \(t.frame)") }
                let size = NSScreen.main?.frame.size ?? CGSize(width: 1920, height: 1080)
                Snapshot.render(HintOverlay(model: model), size: size, to: "\(directory)/hints.png")
            }
            try? lines.joined(separator: "\n").write(toFile: "\(directory)/hints.txt", atomically: true, encoding: .utf8)
            exit(0)
        } else if let index = CommandLine.arguments.firstIndex(of: "--test-desktop"), CommandLine.arguments.count > index + 1 {
            // 개발용: 데스크탑 전환·포커스 시나리오를 실행 중인 Unmouse 로 재현한다 (DevTests 참고).
            let args = CommandLine.arguments
            DevTests.runDesktop(directory: args[index + 1], scenario: args.count > index + 2 ? args[index + 2] : "hotkey")
            exit(0)
        } else if let index = CommandLine.arguments.firstIndex(of: "--dump-wallpaper"), CommandLine.arguments.count > index + 1 {
            let directory = CommandLine.arguments[index + 1]
            Task {
                await Wallpaper.dump(to: directory)
                exit(0)
            }
            app.run()
            return true
        }
        return false
    }
}

@MainActor
enum SettingsWindowCheck {
    static var controller: SettingsWindowController?

    static func run(_ app: NSApplication, directory: String) {
        Preferences.registerDefaults()
        app.setActivationPolicy(.accessory)
        let controller = SettingsWindowController(model: SettingsModel())
        self.controller = controller
        controller.window.orderFrontRegardless()
        var lines: [String] = []
        func shoot(_ tabs: ArraySlice<SettingsTab>) {
            guard let tab = tabs.first else {
                controller.window.orderOut(nil)
                try? lines.joined(separator: "\n").write(toFile: "\(directory)/settings-window.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            controller.model.tab = tab
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let window = controller.window
                lines.append("tab=\(tab.rawValue) title=\(window.title) content=\(Int(window.contentLayoutRect.width))x\(Int(window.contentLayoutRect.height)) top=\(Int(window.frame.maxY)) selected=\(window.toolbar?.selectedItemIdentifier?.rawValue ?? "nil")")
                if let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                    frame.cacheDisplay(in: frame.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(directory)/window-\(tab.rawValue).png"))
                }
                shoot(tabs.dropFirst())
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shoot(ArraySlice(SettingsTab.allCases)) }
        app.run()
    }
}

/// 개발용: 제스처 이벤트 필드 기록. 창 제목·앱 이름·위치 등은 남기지 않고 이벤트 종류와 숫자 필드만 쓴다.
/// 각 줄 끝의 judge 는 GestureBlocker 가 "선택기가 열려 있다면" 내릴 판단이다.
@MainActor
enum GestureLog {
    static var tap: CFMachPort?
    static var state = SwipeBlockState()
    static let start = ProcessInfo.processInfo.systemUptime

    static func run(_ app: NSApplication, seconds: Double) {
        app.setActivationPolicy(.prohibited)
        let mask = (CGEventMask(1) << CGEventMask(DockSwipeSample.gestureEventType))
            | (CGEventMask(1) << CGEventMask(DockSwipeSample.dockControlEventType))
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            MainActor.assumeIsolated { GestureLog.record(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            print("could not create a listen-only gesture tap (trusted=\(AXIsProcessTrusted()))")
            exit(1)
        }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        print("logging gesture events for \(Int(seconds))s (trusted=\(AXIsProcessTrusted())); fields \(DockSwipeSample.loggedFields)")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
        app.run()
    }

    static func record(type: CGEventType, event: CGEvent) {
        let raw = type.rawValue
        guard raw == DockSwipeSample.gestureEventType || raw == DockSwipeSample.dockControlEventType else {
            print("tap notice type=\(String(raw, radix: 16))")
            return
        }
        let fields = DockSwipeSample.loggedFields.map { number -> String in
            let value = CGEventField(rawValue: number).map { event.getIntegerValueField($0) } ?? 0
            return "f\(number)=\(value)"
        }
        let sample = DockSwipeSample(event: event, type: raw)
        let judge = state.handle(sample, isOpen: true, now: ProcessInfo.processInfo.systemUptime)
        print(String(format: "t=%.3f ", ProcessInfo.processInfo.systemUptime - start)
              + "type=\(raw) \(fields.joined(separator: " ")) dockSwipe=\(sample.isDockSwipe) phase=\(sample.phase) motion=\(sample.motion) judge=\(judge)")
    }
}

/// 개발용 실측. 앱 전환은 NSWorkspace 알림을 이 프로세스 안에서만 흉내 낸다 (실제 포커스는 바꾸지 않는다).
@MainActor
enum IdleMeasure {
    static var controller: SwitcherController?

    static func run(_ app: NSApplication, seconds: Double, switchInterval: Double) {
        Preferences.registerDefaults()
        app.setActivationPolicy(.prohibited)
        let controller = SwitcherController()
        self.controller = controller
        controller.prepare()
        let start = Date()
        var samples: [UInt64] = []
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in samples.append(footprint()) }
        if switchInterval > 0 {
            Timer.scheduledTimer(withTimeInterval: switchInterval, repeats: true) { _ in
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            }
        }
        // 준비 단계(첫 수집·첫 캡처)를 지나 10초 뒤부터의 CPU 를 따로 잰다.
        var warmCPU: Double = 0
        var warmCaptures = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            warmCPU = cpuSeconds()
            warmCaptures = CaptureStats.count
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            let wall = Date().timeIntervalSince(start)
            let cpu = cpuSeconds()
            let steady = (cpu - warmCPU) / (wall - 10)
            let mb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1_048_576) }
            print(String(format: "wall=%.0fs switchEvery=%.0fs cpuTotal=%.2fs steadyCPU=%.2f%%", wall, switchInterval, cpu, steady * 100))
            print("footprintMB median=\(mb(samples.sorted()[samples.count / 2])) max=\(mb(samples.max() ?? 0)) end=\(mb(samples.last ?? 0))")
            let all = WindowCatalog.shared.refresh()
            let byLocation = Dictionary(grouping: all) { w -> String in
                switch w.location { case .visible: "visible"; case .otherSpace: "otherSpace"; case .minimized: "minimized"; case .hidden: "hidden" }
            }.mapValues(\.count)
            print("windows=\(all.count) \(byLocation.sorted { $0.key < $1.key })")
            print("captures total=\(CaptureStats.count) afterWarmup=\(CaptureStats.count - warmCaptures) windowLists=\(CaptureStats.windowLists) trusted=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess())")
            exit(0)
        }
        app.run()
    }

    nonisolated static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(usage.ru_utime) + s(usage.ru_stime)
    }

    nonisolated static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}

@MainActor
enum Snapshot {
    static func run(outputDirectory: String) {
        Preferences.registerDefaults()
        let windows = WindowCatalog.shared.list(includeMinimized: true, includeOtherSpaces: true)
        print("windows: \(windows.count)")
        for w in windows { print(" -", w.id, w.appName, "|", w.title, "|", w.location) }

        let model = SwitcherModel()
        model.safeInsets = EdgeInsets(top: 30, leading: 0, bottom: 90, trailing: 0)
        model.contentRect = SwitcherInsets.contentRect(size: CGSize(width: 1728, height: 1117), safe: model.safeInsets)
        model.load(windows, frontmostPID: windows.first?.pid)
        model.expanded = true
        render(SwitcherView(model: model), size: CGSize(width: 1728, height: 1117), to: "\(outputDirectory)/switcher.png")

        model.beginSearch()
        model.query = "s"
        render(SwitcherView(model: model), size: CGSize(width: 1728, height: 1117), to: "\(outputDirectory)/search.png")

        renderSettingsTabs(to: outputDirectory)
    }

    static func render(_ view: some View, size: CGSize, to path: String) {
        guard let rep = bitmap(of: view, size: size) else { return }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }

    /// 설정 창의 탭마다 내용을 그린다 (툴바는 창 장식이라 그림에 들어가지 않는다). settings.png 는 일반 탭.
    static func renderSettingsTabs(to directory: String) {
        let model = SettingsModel()
        for tab in SettingsTab.allCases {
            model.tab = tab
            let size = SettingsWindowController.contentSize(for: model)
            render(SettingsView(model: model), size: size, to: "\(directory)/settings-\(tab.rawValue).png")
        }
        model.tab = .general
        render(SettingsView(model: model), size: SettingsWindowController.contentSize(for: model), to: "\(directory)/settings.png")
    }

    static func image(of view: some View, size: CGSize) -> CGImage? {
        bitmap(of: view, size: size)?.cgImage
    }

    private static func bitmap(of view: some View, size: CGSize) -> NSBitmapImageRep? {
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.backgroundColor = .darkGray
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }
}
#endif
