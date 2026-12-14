import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Unmouse

// 앱별 고정 글자 규칙. 실제 설정에는 아무것도 쓰지 않는다 (저장소는 메모리).

private func appWindow(_ id: CGWindowID, _ bundleID: String?, _ name: String, rank: Int = 0) -> WindowInfo {
    WindowInfo(id: id, pid: pid_t(id), appName: name, title: "", icon: nil,
               frame: CGRect(x: CGFloat(id) * 10, y: 0, width: 800, height: 600), location: .visible, ax: nil, rank: rank,
               bundleID: bundleID, bundleName: name)
}

private func record(_ bundleID: String, _ letter: String, assigned: Int, used: Int = 1) -> AppLetterRecord {
    AppLetterRecord(bundleID: bundleID, letter: letter, assigned: assigned, used: used)
}

@Suite struct AppLetterTests {
    let keys = HintKey.all.map(\.label)

    @Test func candidatesAreNameLettersThenHomeRowThenDigits() {
        let candidates = AppLetters.candidates(name: "Safari", keys: keys)
        #expect(Array(candidates.prefix(5)) == ["S", "A", "F", "R", "I"]) // 이름 글자 (중복 제외)
        #expect(candidates[5] == "D") // 그다음 홈 로우: A S 는 이미 앞에 있다
        #expect(candidates.firstIndex(of: "1")! > candidates.firstIndex(of: "M")!) // 숫자는 글자 뒤
        #expect(Set(candidates).count == keys.count)
    }

    @Test func nonASCIINamesStartFromTheHomeRow() {
        #expect(AppLetters.candidates(name: "카카오톡", keys: keys).prefix(3) == ["A", "S", "D"])
    }

    @Test func newAppGetsTheFirstLetterOfItsName() {
        let result = AppLetters.assign([appWindow(1, "com.apple.Safari", "Safari")], records: [])
        #expect(result.letters[1] == "S")
        #expect(result.changed.isEmpty)
        #expect(result.records.map(\.letter) == ["S"])
    }

    @Test func simultaneousNewAppsAreDecidedInBundleIDOrder() {
        // 화면 순서와 관계없이 bundleID 사전순: com.apple.Safari 가 먼저 S, Slack 은 이름의 다음 글자 L
        let windows = [appWindow(1, "com.tinyspeck.slackmacgap", "Slack"), appWindow(2, "com.apple.Safari", "Safari")]
        let result = AppLetters.assign(windows, records: [])
        #expect(result.letters[2] == "S")
        #expect(result.letters[1] == "L")
        #expect(result.records.map(\.bundleID) == ["com.apple.Safari", "com.tinyspeck.slackmacgap"])
        #expect(result.changed.isEmpty) // 처음 정한 글자는 점선이 아니다
    }

    @Test func homeRowWhenEveryNameLetterIsTaken() {
        let windows = [appWindow(1, "a.first", "S"), appWindow(2, "b.second", "S")]
        let result = AppLetters.assign(windows, records: [])
        #expect(result.letters[1] == "S")
        #expect(result.letters[2] == "A")
    }

    @Test func digitsOnlyWhenLettersRunOut() {
        let letters = HintKey.all.prefix(26).map(\.label)
        let windows = (0..<27).map { appWindow(CGWindowID($0 + 1), String(format: "app.%02d", $0), "x") }
        let result = AppLetters.assign(windows, records: [])
        let given = windows.compactMap { result.letters[$0.id] }
        #expect(Set(given.prefix(26)) == Set(letters))
        #expect(given.last == "1")
        let few = AppLetters.assign(Array(windows.prefix(26)), records: [])
        #expect(few.letters.values.allSatisfy { $0.first?.isLetter == true })
    }

    @Test func storedLettersAreKept() {
        let result = AppLetters.assign([appWindow(1, "com.apple.Safari", "Safari")],
                                       records: [record("com.apple.Safari", "K", assigned: 3)])
        #expect(result.letters[1] == "K")
        #expect(result.changed.isEmpty) // 고정 글자 자체는 표시하지 않는다
    }

    @Test func earlierAssignedAppKeepsTheLetterAndTheOtherGetsADashedStandIn() {
        let records = [record("com.later", "S", assigned: 5), record("com.earlier", "S", assigned: 2)]
        let windows = [appWindow(1, "com.later", "Later"), appWindow(2, "com.earlier", "Earlier")]
        let result = AppLetters.assign(windows, records: records)
        #expect(result.letters[2] == "S")
        #expect(result.letters[1] == "L") // 이름의 첫 글자
        #expect(result.changed == [1])
        // 진 앱의 저장된 글자는 바꾸지 않는다 (다음에 혼자 열리면 다시 S)
        #expect(result.records.first { $0.bundleID == "com.later" }?.letter == "S")
        let alone = AppLetters.assign([appWindow(1, "com.later", "Later")], records: result.records)
        #expect(alone.letters[1] == "S")
        #expect(alone.changed.isEmpty)
    }

    @Test func onlyTheFrontWindowOfAnAppUsesItsLetter() {
        let windows = [appWindow(1, "com.apple.Safari", "Safari", rank: 5), appWindow(2, "com.apple.Safari", "Safari", rank: 1),
                       appWindow(3, nil, "No Bundle", rank: 2)]
        let result = AppLetters.assign(windows, records: [])
        #expect(result.letters[2] == "S") // 가장 앞 창
        #expect(result.letters[1] == "A") // 뒤쪽 창: 남은 홈 로우
        #expect(result.letters[3] == "D")
        #expect(result.records.count == 1) // 뒤쪽 창·bundleID 없는 창은 저장하지 않는다
    }

    @Test func keepsTheFiftyMostRecentlyUsedApps() {
        let old = (0..<60).map { record("old.\($0)", "Q", assigned: $0 + 1, used: $0 + 1) }
        let result = AppLetters.assign([appWindow(1, "new.app", "Zed")], records: old)
        #expect(result.records.count == AppLetters.capacity)
        #expect(result.records.contains { $0.bundleID == "new.app" && $0.letter == "Z" })
        #expect(!result.records.contains { $0.bundleID == "old.0" }) // 가장 오래 안 쓴 것부터 빠진다
        #expect(result.records.contains { $0.bundleID == "old.59" })
        #expect(result.records.map(\.assigned) == result.records.map(\.assigned).sorted())
    }

    @Test func unknownStoredLettersAreIgnored() {
        let result = AppLetters.assign([appWindow(1, "com.apple.Safari", "Safari")],
                                       records: [record("com.apple.Safari", "?", assigned: 1)])
        #expect(result.letters[1] == "S")
    }
}

// MARK: - 선택기에 붙였을 때: 끈 상태의 기존 동작, 검색·키 입력 유지

@MainActor
@Suite struct SwitcherLetterTests {
    private func model(fixed: Bool, store: [AppLetterRecord] = []) -> (SwitcherModel, () -> [AppLetterRecord]) {
        let model = SwitcherModel()
        var saved = store
        model.usesFixedAppLetters = { fixed }
        model.loadAppLetters = { saved }
        model.saveAppLetters = { saved = $0 }
        model.contentRect = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        return (model, { saved })
    }

    private var windows: [WindowInfo] {
        [appWindow(1, "com.apple.Terminal", "Terminal", rank: 0), appWindow(2, "com.apple.Safari", "Safari", rank: 1),
         appWindow(3, "com.apple.Notes", "Notes", rank: 2)]
    }

    @Test func offByDefaultKeepsHomeRowOrder() {
        #expect(UserDefaults(suiteName: UUID().uuidString).map { defaults in
            Preferences.registerDefaults(defaults)
            return defaults.bool(forKey: Preferences.fixedAppLetters)
        } == false)
        let (model, saved) = model(fixed: false)
        model.load(windows, frontmostPID: nil)
        #expect(model.items.compactMap { model.hints[$0.id] } == ["A", "S", "D"])
        #expect(saved().isEmpty) // 끈 상태에서는 아무것도 저장하지 않는다
    }

    @Test func fixedLettersWorkWithKeysAndSearch() {
        let (model, saved) = model(fixed: true)
        model.load(windows, frontmostPID: nil)
        #expect(model.hints[1] == "T")
        #expect(model.hints[2] == "S")
        #expect(model.hints[3] == "N")
        #expect(model.window(forHintKeyCode: UInt16(kVK_ANSI_S))?.id == 2)
        #expect(model.window(forHintKeyCode: UInt16(kVK_ANSI_A)) == nil) // 배정되지 않은 글자는 아무 창도 아니다
        #expect(saved().count == 3)

        model.beginSearch()
        model.query = "saf"
        #expect(model.items.map(\.id) == [2])
        model.endSearch()
        #expect(model.items.count == 3)
        #expect(model.hints[2] == "S") // 검색 후에도 같은 글자

        // 다시 열어도 같은 글자
        model.load(windows.reversed(), frontmostPID: nil)
        #expect(model.hints[1] == "T" && model.hints[2] == "S" && model.hints[3] == "N")
    }
}

// MARK: - VoiceOver 카드 라벨

@Suite struct CardAccessibilityTests {
    @Test func appTitleKeyLocationOrder() {
        let label = CardAccessibility.label(appName: "Safari", title: "Guide", hint: "A", location: .otherSpace("Desktop 2"))
        #expect(label == "Safari, Guide, \(L10n.format("Shortcut %@", "A")), Desktop 2")
    }

    @Test func omitsRepeatedTitleCurrentDesktopAndMissingKey() {
        #expect(CardAccessibility.label(appName: "Notes", title: "Notes", hint: nil, location: .visible) == "Notes")
        #expect(CardAccessibility.label(appName: "Notes", title: "", hint: nil, location: .minimized)
                == "Notes, \(L10n.text("Minimized"))")
    }
}
