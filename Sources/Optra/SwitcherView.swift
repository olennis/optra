import AppKit
import SwiftUI

/// 화면 가장자리에서 카드 영역까지의 여백 (검색 바·키 안내 자리)
enum SwitcherInsets {
    static let top: CGFloat = 118     // 검색 바 + 안내 문구 자리
    static let bottom: CGFloat = 76   // 키 안내 자리
    static let side: CGFloat = 64

    /// 메뉴 막대·Dock 을 피한 영역(safe) 안에서 카드를 펼칠 영역. 패널 좌표계(왼쪽 위 원점).
    static func contentRect(size: CGSize, safe: EdgeInsets) -> CGRect {
        CGRect(x: safe.leading + side, y: safe.top + top,
               width: size.width - safe.leading - safe.trailing - side * 2,
               height: size.height - safe.top - safe.bottom - top - bottom)
    }
}

// MARK: - 메인 뷰

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    var onActivate: (WindowInfo) -> Void = { _ in }
    var onClose: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.overlayStyle) private var style

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let wallpaper = model.wallpaper {
                    // Mission Control 처럼 바탕화면이 깔리고 그 위에 윈도우가 펼쳐진다.
                    // 투명도 줄이기면 거의 불투명한 어두운 막으로 덮는다.
                    Image(decorative: wallpaper, scale: 1)
                        .resizable()
                    Color.black.opacity(style.wallpaperDim)
                } else {
                    VisualEffectBackground()
                    Color.black.opacity(style.blurDim)
                }
            }
            .opacity(model.expanded ? 1 : 0)
            // 배경은 카드보다 빨리 깔려서, 줄어드는 카드 뒤로 실제 윈도우가 비치는 시간을 줄인다.
            .animation(.easeOut(duration: 0.12), value: model.expanded)
            .contentShape(Rectangle())
            .onTapGesture(perform: onClose)

            cards

            chrome
                .opacity(model.expanded ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        // 검색으로 윈도우가 걸러지면 남은 카드가 새 자리로 미끄러진다 (동작 줄이기면 바로 바뀐다).
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: model.query)
    }

    private var cards: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(model.items.enumerated()), id: \.element.id) { _, window in
                let target = model.layout.frames[window.id] ?? .zero
                let source = model.sourceFrame(of: window)
                // 접힌 상태: 실제 윈도우 자리. 화면에 없는 윈도우는 제자리에서 살짝 작게 사라진다.
                let frame = model.expanded ? target : (source ?? target.insetBy(dx: target.width * 0.06, dy: target.height * 0.06))
                let isSelected = window.id == model.selectedID

                WindowCard(
                    window: window,
                    thumbnail: model.thumbnails[window.id],
                    hint: model.isSearching || !model.expanded ? nil : model.hints[window.id],
                    hintChanged: model.changedHints.contains(window.id),
                    isSelected: isSelected && model.expanded
                )
                .frame(width: frame.width, height: frame.height)
                .overlay(alignment: .bottom) {
                    WindowLabel(window: window, isSelected: isSelected)
                        .accessibilityHidden(true) // 카드 라벨에 같은 내용이 들어 있다
                        .frame(width: max(frame.width + MissionLayout.hGap - 8, 120))
                        .offset(y: MissionLayout.labelBlock - 4)
                        .opacity(model.expanded ? 1 : 0)
                }
                .position(x: frame.midX, y: frame.midY)
                .opacity(model.expanded || source != nil ? 1 : 0)
                // 실제 화면과 같은 앞뒤 순서: 지금 쓰던 윈도우가 맨 위에서 줄어든다.
                // 닫힐 때만 이동할 윈도우를 맨 위로 올린다.
                .zIndex(window.id == model.raisedID ? 2_000_000 : Double(1_000_000 - min(window.rank, 999_999)))
                .onTapGesture { onActivate(window) }
                // 동작 줄이기면 크기를 바꾸지 않고 나타나고 사라진다.
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
            }
        }
    }

    private var chrome: some View {
        VStack(spacing: 0) {
            SearchBar(model: model)
                .padding(.top, 16)
            if !model.accessibilityGranted {
                PermissionBanner(message: L10n.text("Only windows on the current screen are shown without Accessibility permission."))
                    .padding(.top, 12)
            } else if !model.screenCaptureGranted {
                PermissionBanner(message: L10n.text("App icons are shown instead of previews without Screen Recording permission."))
                    .padding(.top, 12)
            }
            Spacer(minLength: 0)
            if model.items.isEmpty {
                ContentUnavailableView(
                    model.query.isEmpty ? L10n.text("No Open Windows") : L10n.format("No Results for “%@”", model.query),
                    systemImage: model.query.isEmpty ? "macwindow" : "magnifyingglass",
                    description: Text(model.query.isEmpty ? L10n.text("There are no windows to show.") : L10n.text("Try searching by app name or window title."))
                )
                Spacer(minLength: 0)
            }
            LegendBar(isSearching: model.isSearching, displayStatus: displayStatus,
                      usesDigits: model.hints.values.contains { $0.first?.isNumber == true })
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(model.safeInsets) // 메뉴 막대와 Dock 은 그대로 보이므로 그 안쪽에 배치
    }

    /// 디스플레이가 여러 개일 때만: "LG UltraFine  2/3"
    private var displayStatus: String? {
        guard model.displays.count > 1, let display = model.display,
              let index = model.displays.firstIndex(of: display) else { return nil }
        return "\(display.name)  \(index + 1)/\(model.displays.count)"
    }
}

// MARK: - 윈도우 카드

struct WindowCard: View {
    let window: WindowInfo
    let thumbnail: CGImage?
    let hint: String?
    /// 앱별 고정 글자가 다른 앱과 겹쳐 평소와 다른 글자를 받았다 (배지 테두리 점선)
    var hintChanged = false
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.overlayStyle) private var style

    private let corner = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2)
                    .resizable()
            } else {
                corner
                    .fill(Color(white: 0.24))
                    .overlay {
                        if let icon = window.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 72, maxHeight: 72)
                                .padding(12)
                        }
                    }
            }
        }
        .clipShape(corner)
        .overlay {
            corner.strokeBorder(isSelected ? Color.optraBrand : .white.opacity(style.cardBorder),
                                lineWidth: isSelected ? 4 : 1)
        }
        .overlay {
            // 브랜드 파랑은 그대로 두고 바깥에 흰 보조 테두리를 하나 더 그려 어두운 배경에서도 테두리가 보이게 한다.
            if isSelected { BrandHalo(cornerRadius: 12, opacity: style.brandHalo) }
        }
        .overlay(alignment: .topLeading) {
            if let hint {
                Text(hint)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(minWidth: 28, minHeight: 28)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(hintChanged ? .white.opacity(0.85) : .white.opacity(style.increaseContrast ? 1 : 0.35),
                                          style: StrokeStyle(lineWidth: hintChanged ? 1.5 : 1, dash: hintChanged ? [3, 2.5] : []))
                    }
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .shadow(color: .black.opacity(isSelected ? 0.55 : 0.35), radius: isSelected ? 24 : 12, y: isSelected ? 10 : 5)
        .scaleEffect(isSelected && !reduceMotion ? 1.035 : 1)
        .contentShape(Rectangle())
        .animation(.snappy(duration: 0.16), value: isSelected)
        .accessibilityElement(children: .ignore)
        // 앱 이름, 창 제목, 바로 가기 키, 위치 순. 키는 힌트(hint)가 아니라 라벨에 넣어 카드마다 바로 읽힌다.
        .accessibilityLabel(CardAccessibility.label(appName: window.appName, title: window.title, hint: hint,
                                                    location: window.location))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct WindowLabel: View {
    let window: WindowInfo
    let isSelected: Bool
    @Environment(\.overlayStyle) private var style

    /// 선택된 이름표는 시스템 강조색과 무관하게 브랜드 파랑 위에 흰 글자 (어떤 강조색 설정에서도 대비 4.5:1 이상)
    private var selectedText: Color { .white }

    var body: some View {
        HStack(spacing: 6) {
            if let icon = window.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            }
            Text(window.appName)
                .fontWeight(.semibold)
                .foregroundStyle(isSelected ? selectedText : .primary)
                .layoutPriority(1)
            if !window.title.isEmpty, window.title != window.appName {
                Text(window.title)
                    .foregroundStyle(isSelected ? selectedText.opacity(0.85) : .primary.opacity(style.detailText))
            }
            if let badge {
                Label(badge.text, systemImage: badge.symbol)
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? selectedText : .primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    // 브랜드 파랑 위에서는 밝은 배지(흰 16%)가 대비 4.42 로 모자라 어둡게(검정 20%, 8.23) 깐다.
                    .background(isSelected ? .black.opacity(0.2) : .white.opacity(0.16), in: Capsule())
                    .fixedSize()
            }
        }
        .font(.callout)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        // 선택 안 된 이름표도 어두운 캡슐을 깔아 그림자에만 기대지 않는다 (밝은 바탕화면에서도 흰 글자 4.5:1 이상).
        .background(isSelected ? AnyShapeStyle(Color.optraBrand) : AnyShapeStyle(Color.black.opacity(style.labelBackdrop)),
                    in: Capsule())
        .overlay {
            if style.increaseContrast { Capsule().strokeBorder(.white, lineWidth: 1) }
        }
        .shadow(color: .black.opacity(isSelected || style.reduceTransparency ? 0 : 0.5), radius: 3, y: 1)
        .animation(.snappy(duration: 0.16), value: isSelected)
    }

    private var badge: (text: String, symbol: String)? {
        switch window.location {
        case .visible: nil
        case .otherSpace(let name): (name, "rectangle.on.rectangle")
        case .minimized: (L10n.text("Minimized"), "arrow.down.right.and.arrow.up.left")
        case .hidden: (L10n.text("Hidden"), "eye.slash")
        }
    }
}

extension Color {
    /// 브랜드 파랑 #3350EB (앱 아이콘의 진한 파랑 계열, 디자이너 리뷰 D4-B). 선택 카드 테두리·이름표, 스크롤 영역 외곽선 등
    /// 선택 표시를 시스템 강조색과 무관하게 이 색으로 통일한다. 오버레이는 항상 다크 모드로 그리므로 변형은 하나만 둔다.
    static let optraBrand = Color(.sRGB, red: 0x33 / 255, green: 0x50 / 255, blue: 0xEB / 255)
}

/// 브랜드 파랑 테두리 바깥에 1pt 흰 보조 테두리. #3350EB 는 어두운 앱(#1E1E1E) 위에서 대비 약 2.8:1 이라
/// 색을 바꾸지 않고 흰 테두리로 3:1 이상을 맞춘다 (apple-design 리뷰 D-04). 대비 증가면 흰색 100%.
struct BrandHalo: View {
    let cornerRadius: CGFloat
    let opacity: Double

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius + 1, style: .continuous)
            .strokeBorder(.white.opacity(opacity), lineWidth: 1)
            .padding(-1)
            .allowsHitTesting(false)
    }
}

// MARK: - 상단 검색 바

struct SearchBar: View {
    @ObservedObject var model: SwitcherModel
    @Environment(\.overlayStyle) private var style

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.primary.opacity(style.detailText))
            ZStack(alignment: .leading) {
                SearchField(text: $model.query, isActive: model.isSearching)
                    .opacity(model.isSearching ? 1 : 0)
                if !model.isSearching {
                    Text(L10n.text("Search windows"))
                        .foregroundStyle(.primary.opacity(style.detailText))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.isSearching {
                Text(L10n.format("Windows: %d", model.items.count))
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(style.detailText))
                    .monospacedDigit()
            } else {
                KeyCap("/")
            }
        }
        .font(.system(size: 17))
        .padding(.horizontal, 18)
        .frame(width: 480, height: 46)
        .overlayCapsule()
    }
}

/// 한글 조합 입력이 제대로 되도록 실제 NSTextField 를 쓴다.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var isActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.textColor = .white
        field.placeholderString = L10n.text("App name or window title")
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        let active = isActive
        DispatchQueue.main.async {
            guard let window = field.window else { return }
            let editing = field.currentEditor() != nil
            if active, !editing {
                window.makeFirstResponder(field)
            } else if !active, editing {
                window.makeFirstResponder(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
    }
}

// MARK: - 하단 키 안내

struct LegendBar: View {
    let isSearching: Bool
    var displayStatus: String? = nil
    /// 창이 26개를 넘어 숫자 글자도 쓰는 중이면 범위에 0 – 9 를 함께 보여 준다
    var usesDigits = false

    var body: some View {
        HStack(spacing: 18) {
            if let displayStatus {
                Label(displayStatus, systemImage: "display")
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .fixedSize()
                if !isSearching { LegendItem(["`"], L10n.text("Next display")) }
            }
            if isSearching {
                LegendItem(["←", "↑", "↓", "→"], L10n.text("Navigate"))
                LegendItem(["↩"], L10n.text("Select"))
                LegendItem(["esc"], L10n.text("End search"))
            } else {
                LegendItem(usesDigits ? KeyRange.lettersAndDigits : KeyRange.letters, L10n.text("Jump to window"))
                LegendItem(["←", "↑", "↓", "→"], L10n.text("Navigate"))
                LegendItem(["Space"], L10n.text("Select"))
                LegendItem(["/"], L10n.text("Search"))
                LegendItem(["⌘", ","], L10n.text("Settings"))
                LegendItem(["esc"], L10n.text("Close"))
            }
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .frame(height: 42)
        .overlayCapsule()
    }
}

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    @Environment(\.overlayStyle) private var style

    var body: some View {
        Text(key)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 22)
            .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.primary.opacity(style.keyCapBorder), lineWidth: 1)
            }
    }
}

struct PermissionBanner: View {
    let message: String
    var body: some View {
        Label {
            Text(L10n.format("%@  Open Settings with ⌘, to grant permission.", message))
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .frame(height: 36)
        .overlayCapsule()
    }
}

// MARK: - 배경 블러

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
