import SwiftUI

/// 오버레이(선택기·클릭 힌트·스크롤·토스트)가 손쉬운 사용 > 디스플레이의 "투명도 줄이기"·"대비 증가"에 맞춰 바꾸는 값.
/// 값만 모아 두어 단위 테스트로 대비를 확인한다 (apple-design 리뷰 D-01, D-04, D-11).
struct OverlayStyle: Equatable {
    var reduceTransparency = false
    var increaseContrast = false

    /// 바탕화면 이미지 위에 까는 검정 막. 투명도 줄이기면 거의 불투명한 어두운 단색이 된다.
    var wallpaperDim: Double { reduceTransparency ? 0.86 : 0.22 }
    /// 바탕화면을 못 찍었을 때 블러 위에 까는 검정 막
    var blurDim: Double { reduceTransparency ? 0.9 : 0.38 }
    /// 선택 안 된 창 이름표의 어두운 캡슐. 그림자에만 기대지 않고 밝은 바탕화면에서도 흰 글자가 4.5:1 이상 되게 한다.
    var labelBackdrop: Double { reduceTransparency ? 0.62 : 0.45 }
    /// 반투명 유리 대신 불투명 캡슐을 칠할지
    var usesGlass: Bool { !reduceTransparency }
    /// 캡슐(안내 막대·검색창·토스트) 외곽선. 대비 증가에서만 그린다.
    var capsuleBorder: Double { increaseContrast ? 1 : 0 }
    /// 클릭 힌트·창 글자 배지 테두리
    var badgeBorder: Double { increaseContrast ? 1 : 0.45 }
    /// 키캡 테두리
    var keyCapBorder: Double { increaseContrast ? 1 : 0.14 }
    /// 선택 안 된 카드 테두리
    var cardBorder: Double { increaseContrast ? 0.7 : 0.18 }
    /// 브랜드 파랑 테두리 바깥의 흰 보조 테두리. 어두운 앱 위에서도 외곽선이 3:1 이상 보이게 한다 (색 자체는 그대로).
    var brandHalo: Double { increaseContrast ? 1 : 0.6 }
    /// 안내 막대 설명 글자 (흐린 회색 대신 흰색 85%, 대비 증가면 100%)
    var detailText: Double { increaseContrast ? 1 : 0.85 }
    /// 불투명 캡슐 배경 (투명도 줄이기)
    static let solidCapsule = Color(white: 0.12)
}

extension EnvironmentValues {
    /// 개발용 데모 렌더링에서 시스템 설정 대신 쓸 값
    @Entry var overlayStyleOverride: OverlayStyle?

    /// 지금 시스템 설정에 맞는 오버레이 스타일
    var overlayStyle: OverlayStyle {
        overlayStyleOverride ?? OverlayStyle(reduceTransparency: accessibilityReduceTransparency,
                                             increaseContrast: colorSchemeContrast == .increased)
    }
}

/// 오버레이 캡슐: 평소에는 유리(glass), 투명도 줄이기면 불투명한 어두운 캡슐, 대비 증가면 흰 외곽선.
struct OverlayCapsule: ViewModifier {
    @Environment(\.overlayStyle) private var style

    func body(content: Content) -> some View {
        Group {
            if style.usesGlass {
                content.glassEffect(.regular, in: .capsule)
            } else {
                content.background(OverlayStyle.solidCapsule, in: Capsule())
            }
        }
        .overlay {
            if style.capsuleBorder > 0 {
                Capsule().strokeBorder(.white.opacity(style.capsuleBorder), lineWidth: 1)
            }
        }
    }
}

extension View {
    func overlayCapsule() -> some View { modifier(OverlayCapsule()) }
}

/// 오버레이 안내 막대의 항목 하나: 키캡들 + 설명. "–" 는 키캡이 아닌 범위 표시로 그린다.
struct LegendItem: View {
    let keys: [String]
    let text: String
    @Environment(\.overlayStyle) private var style

    init(_ keys: [String], _ text: String) {
        self.keys = keys
        self.text = text
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                if key == KeyRange.dash {
                    Text(key).foregroundStyle(.primary.opacity(style.detailText))
                } else {
                    KeyCap(key)
                }
            }
            Text(text)
                .fontWeight(.medium)
                .foregroundStyle(.primary.opacity(style.detailText))
                .padding(.leading, 2)
        }
    }
}

/// 글자 범위 표기를 화면마다 같게 쓴다 (D-09): "A – Z", 숫자를 쓸 때 "A – Z  0 – 9".
enum KeyRange {
    static let dash = "–"
    static let letters = ["A", dash, "Z"]
    static let lettersAndDigits = ["A", dash, "Z", "0", dash, "9"]
}
