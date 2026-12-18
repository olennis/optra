import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI
import Testing

@testable import Optra

// apple-design 리뷰(docs/reviews/2026-12-18-apple-design-review.md) 개선 로직

/// WCAG 상대 휘도 대비 (회색 sRGB 값 0...1)
private func contrast(_ a: Double, _ b: Double) -> Double {
    func luminance(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    let (l1, l2) = (luminance(a), luminance(b))
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}

/// 검정을 opacity 만큼 얹은 결과 (회색 sRGB 값)
private func dim(_ base: Double, by opacity: Double) -> Double { base * (1 - opacity) }

@Suite struct OverlayStyleTests {
    /// D-01: 흰 바탕화면 위 선택 안 된 이름표의 흰 글자가 그림자 없이도 본문 기준 4.5:1 을 넘는다.
    @Test(arguments: [false, true])
    func unselectedLabelReadableOnWhiteWallpaper(reduceTransparency: Bool) {
        let style = OverlayStyle(reduceTransparency: reduceTransparency)
        let background = dim(dim(1, by: style.wallpaperDim), by: style.labelBackdrop)
        #expect(contrast(1, background) >= 4.5)
    }

    /// 예전 값(검정 22% 막, 이름표 배경 없음)은 1.7:1 정도였다.
    @Test func previousLabelWasUnreadable() {
        #expect(contrast(1, dim(1, by: 0.22)) < 2)
    }

    @Test func reduceTransparencyMakesSurfacesNearlyOpaque() {
        let style = OverlayStyle(reduceTransparency: true)
        #expect(!style.usesGlass)
        #expect(style.wallpaperDim >= 0.85)
        #expect(style.blurDim >= 0.85)
        #expect(style.labelBackdrop >= 0.55)
        #expect(OverlayStyle().usesGlass)
    }

    @Test func increaseContrastUsesSolidWhiteBorders() {
        let style = OverlayStyle(increaseContrast: true)
        #expect(style.capsuleBorder == 1)
        #expect(style.badgeBorder == 1)
        #expect(style.keyCapBorder == 1)
        #expect(style.brandHalo == 1)
        #expect(style.detailText == 1)
        #expect(OverlayStyle().capsuleBorder == 0)
        #expect(OverlayStyle().detailText >= 0.85)
    }

    /// D-04: 브랜드 파랑은 어두운 앱 위에서 3:1 에 못 미치지만, 흰 보조 테두리는 3:1 을 넘는다.
    @Test func brandHaloVisibleOnDarkApps() {
        let editor = 0x1E / 255.0
        let halo = OverlayStyle().brandHalo * 1 + (1 - OverlayStyle().brandHalo) * editor
        #expect(contrast(halo, editor) >= 3)
    }

    /// D-04: 브랜드 색은 확정 결정(#3350EB) 그대로다.
    @Test func brandColorUnchanged() {
        let color = NSColor(Color.optraBrand).usingColorSpace(.sRGB)!
        #expect(Int((color.redComponent * 255).rounded()) == 0x33)
        #expect(Int((color.greenComponent * 255).rounded()) == 0x50)
        #expect(Int((color.blueComponent * 255).rounded()) == 0xEB)
    }
}

@Suite struct HintSizeTests {
    @Test func defaultIsLargerThanBefore() {
        #expect(HintSize.defaultValue == .medium)
        #expect(HintSize.defaultValue.fontSize > 12)
        #expect(HintSize.defaultValue.minHeight >= 22)
        #expect(HintSize.small.fontSize == 12) // 예전 크기를 고를 수 있다
    }

    @Test func sizesGrow() {
        let sizes = HintSize.allCases
        #expect(sizes.map(\.fontSize) == sizes.map(\.fontSize).sorted())
        #expect(zip(sizes, sizes.dropFirst()).allSatisfy { $0.minHeight < $1.minHeight && $0.anchorInset < $1.anchorInset })
    }

    @Test func unknownOrMissingValueFallsBackToDefault() {
        #expect(HintSize(stored: nil) == .medium)
        #expect(HintSize(stored: "huge") == .medium)
        #expect(HintSize(stored: "large") == .large)
    }

    /// 기본값은 등록만 하고 설정 파일에는 쓰지 않는다. 바꾼 값만 저장된다.
    @Test func registeredDefaultIsNotPersisted() {
        let suite = "OptraTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences.registerDefaults(defaults)
        #expect(HintSize.current(in: defaults) == .medium)
        #expect(defaults.persistentDomain(forName: suite)?[Preferences.hintSize] == nil)
        defaults.set(HintSize.large.rawValue, forKey: Preferences.hintSize)
        #expect(HintSize.current(in: defaults) == .large)
    }

    /// 옛 도메인(Unmouse)에는 이 키가 없으니 이어받기가 새 설정을 건드리지 않고, 사용자가 고른 값도 덮어쓰지 않는다.
    @Test func legacyMigrationDoesNotTouchHintSize() {
        let legacy: [String: Any] = ["showMenuBarIcon": false, "fixedAppLetters": true]
        #expect(LegacyDefaultsMigration.valuesToCopy(legacy: legacy, current: [:])[Preferences.hintSize] == nil)
        let values = LegacyDefaultsMigration.valuesToCopy(legacy: [Preferences.hintSize: "small"],
                                                         current: [Preferences.hintSize: "large"])
        #expect(values.isEmpty)
    }
}

@Suite struct MotionPolicyTests {
    /// D-02: 동작 줄이기면 목록이 바뀌어도 카드가 미끄러지지 않는다.
    @Test func listUpdateRespectsReduceMotion() {
        #expect(MotionPolicy.listUpdate(reduceMotion: true) == nil)
        #expect(MotionPolicy.listUpdate(reduceMotion: false) != nil)
    }

    /// D-05: 닫는 스프링은 패널을 내릴 때 남은 거리가 1% 미만이다 (갑자기 끊기지 않는다).
    @Test func collapseSettlesBeforePanelHides() {
        #expect(MotionPolicy.criticallyDampedRemainder(response: MotionPolicy.collapseResponse,
                                                       after: MotionPolicy.collapseHideDelay) < 0.01)
        #expect(MotionPolicy.criticallyDampedRemainder(response: MotionPolicy.stepAsideResponse,
                                                       after: MotionPolicy.stepAsideDuration) < 0.01)
    }

    @Test func remainderStartsAtOneAndDecreases() {
        #expect(MotionPolicy.criticallyDampedRemainder(response: 0.3, after: 0) == 1)
        #expect(MotionPolicy.criticallyDampedRemainder(response: 0.3, after: 0.1)
                > MotionPolicy.criticallyDampedRemainder(response: 0.3, after: 0.2))
    }
}

@Suite struct ReentryTests {
    /// D-06: 닫히는 중에 다시 누른 키를 버리지 않는다.
    @Test func plainCloseResumes() {
        #expect(SwitcherReentry.action(closingActivatedWindow: false) == .resume)
    }

    @Test func activatingCloseReopensAfterward() {
        #expect(SwitcherReentry.action(closingActivatedWindow: true) == .reopenAfterClose)
    }
}

@Suite struct HintInputTests {
    private let labels = ["AA", "AS", "SA", "SS"]

    @Test func rejectsLettersWithNoMatch() {
        #expect(HintInput.next(typed: "", letter: "D", labels: labels) == .reject)
        #expect(HintInput.next(typed: "A", letter: "D", labels: labels) == .reject)
    }

    @Test func narrowsThenClicks() {
        #expect(HintInput.next(typed: "", letter: "A", labels: labels) == .narrow("A"))
        #expect(HintInput.next(typed: "A", letter: "S", labels: labels) == .click("AS"))
    }

    @Test func singleLetterLabelsClickImmediately() {
        #expect(HintInput.next(typed: "", letter: "S", labels: ["A", "S", "D"]) == .click("S"))
    }
}

@MainActor @Suite struct ScrollKeyTests {
    /// D-08: 스크롤 모드가 쓰는 키는 그대로, 그 밖의 키는 알림 대상이다.
    @Test func handledKeys() {
        for code in [kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_H, kVK_ANSI_L, kVK_DownArrow, kVK_ANSI_D, kVK_ANSI_U,
                     kVK_Space, kVK_ANSI_G, kVK_Tab, kVK_Escape] {
            #expect(ScrollController.handledKeys.contains(code))
        }
        for code in [kVK_ANSI_A, kVK_ANSI_X, kVK_Return, kVK_ANSI_1] {
            #expect(!ScrollController.handledKeys.contains(code))
        }
    }
}

@Suite struct KeyRangeTests {
    /// D-09: 글자 범위는 어디서나 "A – Z" 하나로 쓴다.
    @Test func notation() {
        #expect(KeyRange.letters == ["A", "–", "Z"])
        #expect(KeyRange.lettersAndDigits == ["A", "–", "Z", "0", "–", "9"])
    }
}

@Suite struct HintLayoutTests {
    private func rects(_ centers: [CGPoint], _ labels: [String], _ size: HintSize) -> [CGRect] {
        zip(centers, labels).map { center, label in
            let width = size.badgeWidth(for: label)
            return CGRect(x: center.x - width / 2, y: center.y - size.minHeight / 2, width: width, height: size.minHeight)
        }
    }

    /// 창의 신호등 버튼처럼 20pt 간격의 작은 요소: 어떤 크기에서도 배지가 겹치지 않는다.
    @Test(arguments: HintSize.allCases)
    func closeButtonsDoNotOverlap(size: HintSize) {
        let frames = (0..<3).map { CGRect(x: 10 + CGFloat($0) * 20, y: 10, width: 12, height: 12) }
        let labels = ["J", "K", "L"]
        let placed = rects(HintLayout.centers(frames: frames, labels: labels, size: size), labels, size)
        for (a, b) in zip(placed, placed.dropFirst()) { #expect(a.maxX <= b.minX) }
    }

    /// 떨어져 있는 요소는 원래 자리 그대로 (요소 왼쪽에서 anchorInset 만큼 들어간 곳).
    @Test func separatedTargetsStayPut() {
        let frames = [CGRect(x: 0, y: 0, width: 200, height: 30), CGRect(x: 0, y: 100, width: 200, height: 30)]
        let centers = HintLayout.centers(frames: frames, labels: ["A", "S"], size: .medium)
        #expect(centers == [CGPoint(x: HintSize.medium.anchorInset, y: 15), CGPoint(x: HintSize.medium.anchorInset, y: 115)])
    }

    @Test func wideLabelsAreMeasured() {
        #expect(HintSize.large.badgeWidth(for: "AS") > HintSize.large.badgeWidth(for: "A"))
        #expect(HintSize.small.badgeWidth(for: "A") == HintSize.small.minWidth)
    }
}
