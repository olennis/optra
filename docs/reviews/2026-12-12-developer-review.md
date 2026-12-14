# Unmouse 개발자 리뷰 (2026-12-12)

- 대상: `main` @ `ecfce79` (작업 트리 clean), 커밋 12개, 태그 없음
- 범위: `Sources/Unmouse/*.swift` 전체(약 3,300줄), `Package.swift`, `Resources/Info.plist`, `scripts/*`, `README.md`, `CHANGELOG.md`, 로컬라이즈 문자열
- 방식: 읽기 전용 정적 리뷰. **빌드·실행·계측은 하지 않았다.** 따라서 성능 수치와 런타임 동작은 코드에서 추론한 것이다.
- 표기: **[확인]** = 코드/설정에서 직접 확인한 사실, **[추정]** = 코드 근거는 있으나 실행·계측으로 검증하지 않은 판단
- 비밀값: 저장소에 `.env` 등 비밀 파일 없음, 하드코딩된 API 키·토큰·비밀번호 없음 [확인]. (`token` 검색 결과는 AX 원격 토큰 바이트 배열 `WindowCatalog.swift:249` 로 비밀값이 아님)

---

## 1. 기술 스택·아키텍처 요약

| 항목 | 내용 |
| --- | --- |
| 언어 | Swift (tools 6.0, **언어 모드는 Swift 5** — `Package.swift:13`) |
| 빌드 | SwiftPM 단일 `executableTarget`, Xcode 프로젝트 없음. `scripts/build-app.sh` 가 `.app` 번들을 수동 조립 |
| UI | SwiftUI 뷰를 `NSHostingView` 로 `NSPanel`(테두리 없음, nonactivating) 위에 올림. macOS 26 전용 API(`glassEffect`, `.glassProminent`) 사용 |
| 최소 OS | macOS 26.0 (`Package.swift:7`, `Info.plist:14`) |
| 앱 형태 | `LSUIElement` 메뉴 막대 앱(`Info.plist:16`), `.accessory` 활성화 정책 (`main.swift:52`) |
| 링크 | 비공개 `SkyLight` 프레임워크를 `unsafeFlags` 로 링크 (`Package.swift:16`), Carbon, ScreenCaptureKit, ServiceManagement |

### 주요 모듈

| 파일 | 역할 |
| --- | --- |
| `main.swift` | 진입점. 일반 실행 외에 개발용 CLI 모드 5종(`--snapshot`, `--demo`, `--dump-hints`, `--test-desktop`, `--dump-wallpaper`) 분기 |
| `AppDelegate.swift` | 메뉴 막대 아이템, 메인 메뉴, 설정 창, 단축키 핸들러 연결, 세 모드 상호 배제 |
| `HotKey.swift` | `Shortcut` 모델(UserDefaults에 JSON 저장), `HotKeyCenter`(Carbon `RegisterEventHotKey`) |
| `WindowCatalog.swift` | CGWindowList + AX 로 윈도우 수집, 다른 Space 윈도우는 AX 원격 토큰 무차별 탐색, `WindowFocuser`(비공개 SkyLight 호출로 포커스) |
| `SwitcherController/Model/View.swift` | Mission Control 식 윈도우 선택기. 상태 머신(`closed/loading/open/closing`), 레이아웃(`MissionLayout`), 실시간 썸네일(ScreenCaptureKit) |
| `Hints.swift` | Vimium 식 클릭 힌트. AX 트리 DFS 탐색 → 라벨 → `CGEvent` 마우스 클릭 합성 |
| `Scroll.swift` | 키보드 스크롤. AX 로 스크롤 영역 탐색 → 포인터 이동 → 120Hz 타이머로 스크롤 휠 이벤트 합성 |
| `DesktopSwitcher.swift` | 시스템 "왼쪽/오른쪽 Space 로 이동" 심볼릭 단축키를 읽어 키 이벤트를 합성 |
| `PrivateAPI.swift` | `@_silgen_name` 으로 선언한 CGS/SLPS/AX 비공개 심볼, `SpaceMap` |
| `Wallpaper.swift` | 바탕화면 윈도우를 ScreenCaptureKit 으로 캡처(선택기 배경) |
| `SettingsView.swift` | 설정 UI + `SettingsModel`(권한 폴링, 단축키 녹화, 로그인 항목) |
| `Localization.swift` | `L10n` — en/ko, 설치된 앱과 SwiftPM 빌드 양쪽에서 리소스 번들 탐색 |
| `Demo.swift`, `DevTests.swift` | README 스크린샷 생성용 목업, 실행 중 앱 대상 시나리오 스크립트 (둘 다 **릴리스 바이너리에 포함**) |

### 상태 관리
- 컨트롤러(`@MainActor final class`)가 `Phase` enum 으로 수명주기를 관리하고, 뷰 상태는 `ObservableObject` + `@Published`(`SwitcherModel`, `HintModel`, `ScrollModel`, `SettingsModel`). [확인]
- 영속 상태는 `UserDefaults` 뿐: 단축키 6개(JSON Data), `includeMinimized`, `includeOtherSpaces`, `showMenuBarIcon`, 진단용 `lastLaunchStatus`. [확인] (`HotKey.swift:39-49`, `SwitcherController.swift:473-481`, `AppDelegate.swift:31`)
- 싱글턴: `HotKeyCenter.shared`, `WindowCatalog.shared`. `WindowCatalog` 는 `NSLock` 으로 캐시 보호. [확인]

### 이벤트 처리 방식
- **전역 단축키**: Carbon `RegisterEventHotKey` + `InstallEventHandler` → `DispatchQueue.main.async` 로 핸들러 호출 (`HotKey.swift:134-166`). CGEventTap·전역 NSEvent 모니터는 **쓰지 않는다** → 입력 모니터링 권한 불필요. [확인]
- **모드 내 키 입력**: key 가 될 수 있는 `SwitcherPanel.sendEvent` 오버라이드에서 가로챔 (`SwitcherController.swift:14-18`).
- **출력 이벤트 합성**: `CGEvent.post(tap: .cghidEventTap)` — 마우스 클릭(`Hints.swift:304-324`), 스크롤 휠(`Scroll.swift:252-256`), Space 이동 키(`DesktopSwitcher.swift:39-44`). 손쉬운 사용 권한 필요.
- **시스템 변화 감지**: `NSWorkspace` 알림 6종 + 4초 반복 타이머로 윈도우 목록 갱신 (`SwitcherController.swift:67-86`).
- **스레딩**: AX/CGWindowList 수집은 글로벌 큐, 결과는 `Task { @MainActor }` 로 반영. 썸네일은 Swift Concurrency `TaskGroup`.

전반적 평가: 기능 대비 코드가 작고 주석(한국어)이 "왜"를 잘 설명한다. 상태 머신·사전 준비(prewarm)·빠른 경로(quickList) 같은 설계 의도가 명확하다. 반면 **비공개 API 의존, 상시 백그라운드 작업량, 테스트 부재, 배포 파이프라인 부재**가 디벨롭 단계의 주요 부채다.

---

## 2. 버그·리스크

### 2.1 크래시 가능성

| # | 내용 | 근거 | 구분 |
| --- | --- | --- | --- |
| B1 | 비공개 함수 반환형을 **non-optional `CFArray`** 로 선언. 함수가 NULL 을 돌려주면(연결 오류, OS 변경) Swift 는 non-null 로 가정하므로 브리징 시 크래시/UB. `SpaceMap.current()` 는 4초마다·모든 목록 수집마다 호출됨 | `PrivateAPI.swift:13-17`, 호출 `PrivateAPI.swift:81,111` | 선언은 [확인], NULL 반환 발생 여부는 [추정] |
| B2 | `@_silgen_name` 은 **Swift 호출 규약**으로 심볼을 부른다. C 함수에 쓰는 것은 공식 미지원이며, 현재 arm64 에서 단순 인자형이라 우연히 맞는 상태. 컴파일러/OS 변경 시 깨질 수 있음 | `PrivateAPI.swift:7-43` | 사용 [확인], 실제 오작동 [추정] |
| B3 | 개발용 경로의 강제 언랩 `NSScreen.main!`, `NSScreen.screens.first!` — 헤드리스/화면 없음 상태에서 크래시. 릴리스 바이너리에 포함됨 | `Wallpaper.swift:42-43` | [확인] (개발 모드 한정) |

그 외 일반 경로의 강제 언랩은 `MissionLayout` 의 `sizes[w.id]!` 정도이며 같은 배열로 채운 직후라 안전하다 [확인] (`SwitcherModel.swift:84-137`).

### 2.2 경쟁 조건

| # | 내용 | 근거 | 구분 |
| --- | --- | --- | --- |
| R1 | `scheduleRefresh` 의 `refreshing` 플래그는 자기 자신만 막는다. `show()`·`followSpaceChange()` 가 **별도로** `WindowCatalog.refresh()` 를 글로벌 큐에서 돌려 전체 수집이 동시에 2~3개 실행될 수 있음. 락 덕분에 크래시는 없지만, (a) AX 호출·무차별 탐색이 중복되고 (b) 먼저 시작한 수집이 나중에 끝나면 `cache` 를 **오래된 결과로 덮어씀**(last-writer-wins) | `SwitcherController.swift:90-108, 125-134, 277-290`, `WindowCatalog.swift:54-58` | [확인] |
| R2 | `DesktopSwitcher.move` 가 꺼져 있던 시스템 단축키를 켜고 0.3초 뒤 끈다. 0.3초 안에 두 번 누르면 두 번째 호출은 `wasEnabled == true` 로 읽어 끄기를 예약하지 않고, 첫 번째 예약이 두 번째 이벤트 처리 전에 끌 가능성이 있음. 또 앱이 그 0.3초 사이에 종료되면 사용자가 꺼 둔 시스템 설정이 **켜진 채 남음** | `DesktopSwitcher.swift:35-51` | 코드 [확인], 설정 영속 여부 [추정] |
| R3 | `close()` 는 `.closing` 동안 0.22초간 모든 `show()/toggle()` 를 무시 → 빠르게 ⌥Tab 을 다시 누르면 입력이 사라짐 | `SwitcherController.swift:36-42, 228-252` | [확인] (UX 이슈) |
| R4 | 열린 직후 정확한 목록이 도착하면 `model.update` 만 하고 `startLiveThumbnails` 를 다시 시작하지 않음 → 빠른 경로에 없던 윈도우는 열려 있는 동안 아이콘으로만 보임 (`followSpaceChange` 경로는 재시작함) | `SwitcherController.swift:130` vs `282, 297` | [확인] |
| R5 | 메뉴 막대 메뉴의 "윈도우 선택기 열기"/"클릭 힌트" 는 단축키 경로와 달리 다른 모드를 닫지 않음 → 메뉴로 열면 세 모드 상호 배제가 깨질 수 있음 | `AppDelegate.swift:157-172` vs `43-73` | [확인] |
| R6 | Swift 6 툴체인이지만 언어 모드 5 라 컴파일러가 데이터 경쟁을 검사하지 않음. `WindowInfo`(AXUIElement, NSImage 포함, 비-Sendable)가 스레드 간 이동, `HotKeyCenter` 는 격리 없음 | `Package.swift:13`, `WindowCatalog.swift:4-27`, `HotKey.swift:125-131` | [확인] |

### 2.3 메모리/리소스 누수

| # | 내용 | 근거 | 구분 |
| --- | --- | --- | --- |
| M1 | 바탕화면을 **디스플레이 원본 Retina 해상도**로 모든 디스플레이마다 캡처해 상시 보관. 5K 화면이면 장당 약 59MB(5120×2880×4B). prewarm 마다(=앱 전환마다) 재캡처 | `SwitcherModel.swift:387-398`, `Wallpaper.swift:16-18`, 호출 `SwitcherModel.swift:364` | 코드 [확인], 수치는 계산 [추정] |
| M2 | 썸네일을 윈도우당 최대 1200px 로 모든 윈도우(다른 Space·최소화 포함) 상시 보관. 30개면 대략 100MB 안팎 | `SwitcherController.swift:58`, `SwitcherModel.swift:358-373` | [추정] (계측 필요) |
| M3 | `NotificationCenter` 옵저버·4초 타이머·`KVO` 를 해제하지 않음. 다만 `AppDelegate`/`SwitcherController` 가 앱 수명과 같아 실질 누수는 아님 | `SwitcherController.swift:69-84` | [확인] (실害 낮음) |
| M4 | `axCache` 는 살아 있는 윈도우 ID 로 정리됨 → 누수 없음 | `WindowCatalog.swift:116-119` | [확인] |

### 2.4 권한(접근성 등) 처리

- 손쉬운 사용: `AXIsProcessTrusted()` 로 기능별 게이트, 없으면 설정 창으로 안내 [확인] (`Hints.swift:190`, `Scroll.swift:82`, `DesktopSwitcher.swift:21`, `AppDelegate.swift:81`). 설정 창은 1초 폴링으로 권한 변화를 반영 (`SettingsView.swift:24-43`). 양호.
- 화면 녹화: `CGPreflightScreenCaptureAccess()` 로 확인 후 없으면 아이콘으로 대체. 허용 후 **재실행 필요**를 UI/README 가 안내 [확인] (`SettingsView.swift:171`, `README.md:99`). 재실행 버튼은 없음.
- 권한이 **취소**되었을 때(런타임 중 해제) 처리: 매 호출 시 다시 확인하므로 기능은 멈추지만 사용자 안내는 다음 실행/설정 창에서만 [확인].
- 클릭 힌트가 Chromium 계열/Electron 에 `AXEnhancedUserInterface`/`AXManualAccessibility` 를 **켜고 끄지 않음** (`Hints.swift:53-56`). `AXEnhancedUserInterface` 는 다른 윈도우 관리 도구에서 Chrome 윈도우 이동·크기 조절 애니메이션 지연, 해당 앱 CPU 증가를 일으키는 것으로 알려져 있음. [코드 확인 / 부작용은 추정]
- ad-hoc 서명 시 빌드마다 TCC 권한 초기화 — README 에 명시 [확인] (`build-app.sh:21-24`, `README.md:113`).

### 2.5 macOS 버전 호환

- 최소 macOS 26 고정. Liquid Glass API 때문에 하위 버전 빌드 불가 [확인]. 사용자 기반이 macOS 26 이상으로 제한됨 → §8 결정 항목.
- 비공개 API 9종(`CGSCopyManagedDisplaySpaces`, `CGSCopySpacesForWindows`, `_AXUIElementCreateWithRemoteToken`, `_SLPSSetFrontProcessWithOptions`, `SLPSPostEventRecordTo`, `CGSGet/Set/IsSymbolicHotKey*` 등)과 **바이트 오프셋을 하드코딩한 WindowServer 이벤트 레코드** (`WindowCatalog.swift:296-307`), 바탕화면 윈도우 제목 `"Wallpaper"` 접두사 가정 (`Wallpaper.swift:11`), Space 딕셔너리 키 `"id64"/"ManagedSpaceID"/"type"` 가정 (`PrivateAPI.swift:85-107`). OS 마이너 업데이트에서도 조용히 깨질 수 있음 [확인된 의존 / 깨질 시점은 추정].
- `GetProcessForPID` 는 10.9부터 deprecated 된 API [확인] (`PrivateAPI.swift:25`).
- 실패 시 대부분 `try?`/`_ =` 로 결과를 버려서 **깨져도 증상만 있고 로그가 없음** → 호환성 회귀 탐지가 어려움.

### 2.6 샌드박스/서명/공증

- App Sandbox: 사용 불가 [확인] — 다른 앱 AX 접근, 이벤트 합성, 비공개 API. Mac App Store 배포 불가 (README 도 명시 `README.md:117`).
- 서명: `codesign --force --sign` 만 수행. **Hardened Runtime(`--options runtime`), `--timestamp`, 엔타이틀먼트 파일 없음** [확인] (`build-app.sh:24`). → 이 상태로는 **공증(notarization) 불가**, 다른 Mac 에 배포 시 Gatekeeper 차단.
- 서명 ID 자동 선택이 `Apple Development|Developer ID Application` 중 **먼저 나오는 것** [확인] (`build-app.sh:23`). 배포용(Developer ID)과 개발용이 섞일 수 있음.
- 비공개 프레임워크 링크 자체는 공증을 막지 않는 것이 일반적이다(공증은 악성코드 검사·서명 검증 위주) [추정 — 실제 공증 제출로 확인 필요].

---

## 3. 보안·프라이버시

### 3.1 민감 권한 사용 범위

| 권한 | 사용처 | 범위 평가 |
| --- | --- | --- |
| 입력 모니터링 | **사용 안 함** [확인] — Carbon 핫키 + 자기 패널의 키 이벤트만 받음. 전역 키 로깅 없음 | 매우 양호 |
| 손쉬운 사용 | 윈도우 목록·제목·포커스(AX), 클릭 힌트 AX 트리 탐색, 마우스 클릭/스크롤/키 이벤트 합성 | 기능에 필요한 만큼. 단 AX 로 **다른 앱 트리 전체를 읽는 권한**이라 결과적으로 강력 |
| 화면 녹화 | 윈도우 썸네일, 바탕화면 캡처 | 선택기가 **닫혀 있어도** 앱 전환 때마다 모든 윈도우를 캡처해 메모리에 보관 (`SwitcherController.swift:70-75, 100-102`) — 기능상 의도(즉시 표시)지만 프라이버시 관점에서 "상시 화면 수집" 에 가까움 |

### 3.2 데이터 저장·전송
- **네트워크 코드 없음** [확인] (`URLSession`/`http` 검색 결과 없음). 분석·텔레메트리·업데이트 확인도 없음.
- 디스크 기록: UserDefaults(설정, `lastLaunchStatus` 권한 상태 문자열) [확인]. 화면 캡처는 일반 실행 경로에서 디스크에 쓰지 않음 [확인]. 개발 모드만 PNG/TXT 기록 (`main.swift:35,81`, `Wallpaper.swift:48,56`, `DevTests.swift` 다수).

### 3.3 위험 요소

- **S1. 릴리스 바이너리에 개발용 CLI 모드가 그대로 포함** [확인] (`main.swift:7-48`). `open -n /Applications/Unmouse.app --args --snapshot <dir>` 처럼 **앱 번들로 실행하면 TCC 책임 주체가 Unmouse 가 될 수 있어**(DevTests 주석이 바로 이 방식을 권장, `DevTests.swift:5-6`), 권한 없는 로컬 프로세스가 Unmouse 의 손쉬운 사용·화면 녹화 권한을 빌려
  - 모든 윈도우의 앱 이름·**제목** 목록을 stdout/PNG 로 얻고 (`--snapshot`, `main.swift:61-76`; 윈도우 제목에는 메일 제목·문서명 등이 들어감),
  - 임의 앱의 AX 요소 좌표를 기록하고 (`--dump-hints --bundle <id>`),
  - 바탕화면을 캡처하고 (`--dump-wallpaper`),
  - 합성 키 입력 시나리오를 실행할 수 있다 (`--test-desktop`).
  
  출력 경로 검증도 없음. "혼동된 대리인(confused deputy)" 형태의 권한 프록시. 실제 TCC 귀속은 **[추정] — 검증 필요**. 공개 배포 전 반드시 제거하거나 `#if DEBUG` 로 감싸야 함.
- **S2.** 클릭 힌트는 AX 트리에서 **좌표·역할만** 읽고 텍스트 값은 읽지 않음 [확인] (`Hints.swift:42` 속성 목록). 좋은 최소화 설계.
- **S3.** `SLPSPostEventRecordTo` 로 WindowServer 에 원시 이벤트 레코드를 보내는 코드는 잘못된 오프셋이면 다른 앱 상태를 꼬이게 할 수 있음 [추정] (`WindowCatalog.swift:296-307`).
- **S4.** 시스템 심볼릭 단축키를 일시적으로 켜는 것은 사용자 시스템 설정을 변경하는 동작이다 (R2 참고). 사용자 고지 없음.

---

## 4. 성능 (상시 실행 앱 관점)

> 계측하지 않았다. 아래는 코드 경로 기반 추정이며, Instruments(Time Profiler, Energy Log)로 확인이 필요하다.

| # | 상시 작업 | 비용 추정 | 근거 |
| --- | --- | --- | --- |
| P1 | **4초 주기 타이머**가 선택기가 닫혀 있어도 전체 수집 실행: `CGWindowListCopyWindowInfo` 2회 + 실행 중 모든 앱에 AX 호출(창 목록, 창마다 subrole/title/minimized) + 다른 Space 창마다 `CGSCopySpacesForWindows` | 앱 수·창 수에 비례. 응답 없는 앱이 있으면 호출당 최대 0.3초 타임아웃. 하루 21,600회 | `SwitcherController.swift:82-84`, `WindowCatalog.swift:96-130, 176-245` |
| P2 | AX 요소를 못 찾은 다른 Space 창은 **매 수집마다 무차별 탐색 재시도**(앱당 최대 1000회 원격 토큰 생성, 최대 120ms). 실패 결과는 캐시하지 않음 | 해당 창이 있는 환경에서 4초마다 앱당 ~120ms CPU | `WindowCatalog.swift:192-205, 248-267` |
| P3 | **앱 전환·실행·종료·숨김·Space 변경마다** 모든 윈도우 썸네일(최대 1200px) + 모든 디스플레이 바탕화면(원본 해상도) 캡처 | ScreenCaptureKit 캡처는 GPU/WindowServer 부하. 앱 전환이 잦은 사용자에게 가장 큰 상시 비용일 가능성 | `SwitcherController.swift:70-75, 100-102`, `SwitcherModel.swift:358-398` |
| P4 | 선택기 열린 동안 400ms 간격으로 화면의 모든 창 재캡처 | 열린 동안만이므로 수용 가능 | `SwitcherModel.swift:324-345` |
| P5 | 스크롤 모드 동안 120Hz 타이머(`.common` 모드) | 모드 중에만. 움직임 없을 때도 틱은 돈다 | `Scroll.swift:119-124, 223-247` |
| P6 | 클릭 힌트 AX 탐색: 최대 8000 노드/700 대상/700ms 데드라인 | 요청 시에만. 상한이 있어 양호 | `Hints.swift:77-82` |
| P7 | `quickList()` 가 메인 스레드에서 `CGWindowListCopyWindowInfo` 2회 | 수 ms, 키 입력 직후 1회라 수용 가능 | `SwitcherController.swift:118`, `WindowCatalog.swift:62-81` |

긍정적인 점: AX 메시징 타임아웃 설정(0.1~0.4초), 탐색 상한·데드라인, `concurrentPerform` 병렬화, 닫혀 있을 때 실시간 캡처 중지, 열 때 즉시 표시를 위한 캐시 설계는 잘 되어 있다.

---

## 5. 코드 품질

### 구조
- 파일 단위 책임 분리는 명확하다. 다만 컨트롤러가 패널 생성·키 처리·좌표 변환·스레딩을 모두 가져 **SwitcherController 487줄**로 비대해지는 중.
- `SwitcherPanel` 이름의 패널을 세 컨트롤러가 거의 같은 설정으로 각각 생성 (`SwitcherController.swift:308-330`, `Hints.swift:252-268`, `Scroll.swift:137-154`) → 중복.
- AppKit 좌표 ↔ CoreGraphics 좌표 변환이 **6곳**에 복붙 (`SwitcherModel.swift:35-40`, `SwitcherController.swift:199-200`, `Hints.swift:206-209`, `Scroll.swift:96-99`, `Wallpaper.swift:28-31, 42-44`) → `NSScreen.cgFrame` 확장 하나로 정리 가능. 다중 디스플레이 버그의 온상.
- 상위 수준 분기 결정(어떤 모드가 동시에 열릴 수 있는지)이 `AppDelegate` 클로저에 흩어져 있고 메뉴 경로와 불일치 (R5).

### 중복·잔재
- `WindowCatalog.list()` 의 위치 필터와 `applyPreferences()` 필터가 같은 로직 (`WindowCatalog.swift:83-94, 122-129`).
- 죽은 코드: `SwitcherModel.waitForFirstThumbnails`·`firstRoundDone` (`SwitcherModel.swift:347-355`, 호출처 없음), `WindowInfo.aspectRatio` (`WindowCatalog.swift:23-26`, 호출처 없음) [확인].
- 이전 프로젝트 이름 잔재: 핫키 시그니처 `'KPLT'`(KeyPilot) (`HotKey.swift:137`), `scripts/check-localization.py` 의 `DuoIcon` 분기 (`:10, 48-51, 76`), 로컬 `build/KeyPilot.app` [확인]. 다른 앱에서 복사한 스크립트가 섞여 있음.
- `DevTests.swift` 의 시나리오들이 키 코드 숫자(48, 49, 53, 123, 124)를 하드코딩, 결과 파일 쓰기 코드가 7번 반복.

### 에러 처리·로깅
- `try?`, `_ =` 로 에러를 광범위하게 버림 (ScreenCaptureKit, CGS 호출, 파일 쓰기). [확인]
- **로깅 체계 없음**: `os.Logger`/`OSLog` 사용 0건, `print` 는 개발 모드뿐 [확인]. 사용자 환경 문제를 재현할 단서가 `lastLaunchStatus` 한 줄뿐 (`AppDelegate.swift:31`).
- 시작 시 단축키 등록 실패가 여러 개여도 마지막 하나만 표시 (`AppDelegate.swift:75-78`).

### 테스트 커버리지·테스트 가능성
- **자동화 단위 테스트 0개**, `Tests/` 타깃 없음, CI 없음(`.github` 없음) [확인].
- 있는 검증: `scripts/check-localization.py`(키 일치·플레이스홀더·소스 커버리지·언어 선택 12케이스 — 품질 좋음), `DevTests`(실제 데스크톱을 조작하는 수동 시나리오, 결과는 사람이 읽어야 함), `--demo` 스크린샷.
- 순수 로직인데 테스트가 없는 것: `MissionLayout.compute`, `HintScanner.labels`, `SpaceMap.neighbor`, `SwitcherDisplay.owner`, `SwitcherModel` 선택 이동/`update`/검색 필터, `Shortcut` 인코딩·`KeyNames`, `ScrollController` 가속 계산. 대부분 바로 테스트 가능하다.
- 걸림돌: 단일 `executableTarget` + 시스템 API 를 정적 함수로 직접 호출(`WindowCatalog.shared`, `AXIsProcessTrusted()` 직접 호출) → 의존성 주입 지점이 없음.

---

## 6. 빌드·배포

| 항목 | 현황 | 근거 |
| --- | --- | --- |
| 빌드 | `swift build -c release` → 수동 번들 조립 → 서명. 간단하고 동작 가능 | `scripts/build-app.sh` |
| 아키텍처 | 호스트 아키텍처만 빌드 (유니버설 아님) | `build-app.sh:7` [확인] |
| 아이콘 | `build/AppIcon.icns` 가 있으면 재생성 안 함 → `make-icon.swift` 수정이 반영 안 될 수 있음 | `build-app.sh:15-18` [확인] |
| 버전 | `CFBundleShortVersionString 1.0`, `CFBundleVersion 1` **하드코딩**, git 태그 없음, CHANGELOG 는 전부 `Unreleased` | `Info.plist:10-11`, `CHANGELOG.md:3` [확인] |
| 서명/공증 | Hardened Runtime·타임스탬프·공증·스테이플 없음 | §2.6 |
| 배포물 | DMG/ZIP 생성 없음. 설치 방법은 "소스 클론 후 빌드"뿐 | `README.md:101-113` |
| 업데이트 | 자동 업데이트(Sparkle 등) 없음 | [확인] |
| CI | 없음 | [확인] |
| 설치 스크립트 | `--install` 은 `/Applications/Unmouse.app` 을 `rm -rf` 후 복사. 의도된 동작이나 확인 없이 삭제 | `build-app.sh:30-36` |
| Info.plist | `LSApplicationCategoryType`, `NSHumanReadableCopyright` 없음 | [확인] |
| 번들 ID | `app.unmouse.Unmouse` — 도메인 소유 여부 확인 필요 | `Info.plist:7` |

**릴리스 준비 상태: "개발자 본인 Mac 용 빌드" 수준.** 다른 사람에게 바이너리를 배포하려면 Developer ID 서명 + Hardened Runtime + 공증 + 버전 체계 + 개발 모드 제거가 최소 요건.

---

## 7. 개선 제안

형식: 문제 → 제안 → 기대 효과 → 난이도 → 우선순위

### P0 (배포 전 반드시)

**I-1. 릴리스 바이너리의 개발용 CLI 모드 제거**
- 문제: `--snapshot/--dump-hints/--test-desktop/--dump-wallpaper/--demo` 가 릴리스에 포함되어 Unmouse 권한을 빌려 쓸 수 있는 경로가 됨 (S1).
- 제안: 별도 실행 타깃(`UnmouseDevTools`)으로 분리하거나 최소한 `#if DEBUG` 로 감싼다. `--demo` 가 필요하면 권한이 필요 없는 경로만 남긴다.
- 기대 효과: 권한 프록시 위험 제거, 바이너리 축소, `main.swift` 단순화.
- 난이도: 하 / 우선순위: **P0**

**I-2. 배포용 서명·공증 파이프라인**
- 문제: Hardened Runtime·공증 없음 → 다른 Mac 에서 실행 불가 수준의 Gatekeeper 경고 (§2.6).
- 제안: `codesign --options runtime --timestamp --sign "Developer ID Application: …"`, `notarytool submit --wait`, `stapler staple`, DMG/ZIP 생성 스크립트(`scripts/release.sh`) 추가. 개발 빌드와 배포 빌드 ID 를 분리.
- 기대 효과: 일반 사용자 배포 가능.
- 난이도: 중 / 우선순위: **P0** (외부 배포를 할 경우)

**I-3. 비공개 API 선언을 C 헤더로 옮기고 nullable 처리**
- 문제: B1·B2 — non-null 가정과 Swift 호출 규약.
- 제안: `Sources/CPrivate/include/private.h` C 타깃(모듈맵)에 정확한 C 프로토타입(`CFArrayRef _Nullable`, `CF_RETURNS_RETAINED`)을 선언하고 Swift 에서 import. 반환값 nil 처리.
- 기대 효과: OS 업데이트 시 크래시 대신 기능 저하로 실패. 소유권(+1) 의미도 컴파일러가 보장.
- 난이도: 하~중 / 우선순위: **P0**

### P1 (다음 몇 번의 반복 안에)

**I-4. 상시 백그라운드 작업 축소**
- 문제: P1~P3 — 4초 전체 수집, 앱 전환마다 전체 썸네일 + 원본 해상도 바탕화면 캡처.
- 제안: (a) 4초 타이머 → AX 옵저버(`kAXWindowCreated/UIElementDestroyed/TitleChanged`) 기반 증분 갱신 또는 최소 주기 연장 + 사용자 유휴 시 중지, (b) prewarm 캡처는 "현재 Space·현재 디스플레이의 보이는 창"만, 디바운스 1~2초, (c) 썸네일 해상도를 카드 실제 표시 크기 기준(대략 600px)으로, (d) 바탕화면은 0.5x 이하로 캡처하고 Space/디스플레이 변경 시에만 갱신, (e) 무차별 탐색 실패 창은 일정 시간 음성 캐시.
- 기대 효과: 상시 CPU·GPU·메모리(수십~수백 MB 가능) 감소, 배터리 영향 축소. 화면 수집 빈도 감소로 프라이버시도 개선.
- 난이도: 중 / 우선순위: **P1** — 먼저 Instruments 로 기준선을 잰 뒤 진행 권장

**I-5. 윈도우 수집 단일 비행(single-flight)화**
- 문제: R1 — 동시 수집과 오래된 결과로 캐시 덮어쓰기.
- 제안: `WindowCatalog` 를 actor 로 바꾸거나 세대 번호(generation)를 두어 오래된 결과를 버린다. 진행 중 수집이 있으면 그 결과를 함께 기다린다.
- 기대 효과: 중복 AX 부하 제거, 목록 일관성.
- 난이도: 중 / 우선순위: **P1**

**I-6. 단위 테스트 타깃 도입 + 로직 분리**
- 문제: 자동 테스트 0개 (§5).
- 제안: `UnmouseCore` 라이브러리 타깃으로 `MissionLayout`, `HintScanner.labels`, `SpaceMap.neighbor`, `SwitcherDisplay.owner`, `Shortcut`, `SwitcherModel` 선택/필터 로직을 옮기고 `swift test`(Swift Testing) 추가. 시스템 의존(`AXIsProcessTrusted`, `WindowCatalog`)은 프로토콜로 주입.
- 기대 효과: 리팩터링 안전망, 회귀 방지. 레이아웃·라벨은 경계 케이스(0개, 1개, 26/27개, 676/677개, 다중 디스플레이)가 많아 효과 큼.
- 난이도: 중 / 우선순위: **P1**

**I-7. 구조화 로깅 (`os.Logger`)**
- 문제: 실패가 조용히 사라짐, 사용자 문제 진단 불가.
- 제안: 서브시스템 `app.unmouse.Unmouse`, 카테고리(hotkey, catalog, capture, focus, private-api)별 `Logger`. 윈도우 제목 등은 `privacy: .private`. 비공개 API 실패, 핫키 등록 실패, 캡처 실패, 수집 소요 시간을 기록.
- 기대 효과: OS 업데이트 후 깨짐을 빠르게 감지, `log stream` 으로 사용자 지원 가능.
- 난이도: 하 / 우선순위: **P1**

**I-8. 시스템 심볼릭 단축키 토글 안정화**
- 문제: R2.
- 제안: 켜기/끄기를 참조 카운트로 관리(마지막 이동 후 0.3초에 끄기), `applicationWillTerminate` 에서 원복, 사용자에게 "시스템 단축키를 켜 두면 더 안정적" 안내.
- 기대 효과: 연타 시 실패 방지, 사용자 시스템 설정 오염 방지.
- 난이도: 하 / 우선순위: **P1**

**I-9. 버전 체계·릴리스 기록**
- 문제: 버전 하드코딩, 태그 없음.
- 제안: SemVer 결정 → `Info.plist` 버전을 빌드 스크립트에서 `git describe`/`VERSION` 파일로 주입, 릴리스마다 태그 + CHANGELOG 섹션.
- 기대 효과: 버그 리포트와 빌드 대응, 업데이트 도입의 전제.
- 난이도: 하 / 우선순위: **P1**

**I-10. Chromium `AXEnhancedUserInterface` 부작용 관리**
- 문제: 켜고 끄지 않아 Chrome 동작에 영향 가능 (§2.4).
- 제안: 스캔 후 원래 값으로 되돌리거나, `AXManualAccessibility` 만으로 충분한지 브라우저별 확인 후 최소화.
- 기대 효과: 다른 앱에 대한 부작용 제거.
- 난이도: 하 / 우선순위: **P1** (검증 필요)

### P2 (정리·품질)

**I-11. 좌표 변환·패널 생성 공통화**
- 문제: 6곳 복붙 좌표 변환, 3곳 패널 설정 중복.
- 제안: `NSScreen.cgFrame`, `NSScreen.containing(cgPoint:)`, `OverlayPanel.make(level:ignoresMouse:)` 헬퍼.
- 기대 효과: 다중 디스플레이 버그 감소, 코드 감소.
- 난이도: 하 / 우선순위: P2

**I-12. 모드 코디네이터 도입**
- 문제: 상호 배제 로직이 핸들러에 흩어지고 메뉴 경로와 불일치 (R5).
- 제안: `ModeCoordinator.activate(.switcher/.hints/.scroll)` 하나로 진입을 모은다.
- 기대 효과: 상태 일관성, 새 모드 추가 쉬움.
- 난이도: 하 / 우선순위: P2

**I-13. 작은 버그 정리**
- R4: `show()` 의 `.open` 갱신 경로에서 `startLiveThumbnails` 재시작.
- R3: `.closing` 중 단축키 입력을 큐잉해 닫힘 후 다시 열기.
- 메뉴 항목 `showHints`/`startScrolling` 의 0.3초 고정 지연을 메뉴 닫힘 알림(`menuDidClose`) 기반으로.
- 시작 시 단축키 등록 실패 전부 표시.
- 난이도: 하 / 우선순위: P2

**I-14. 잔재·죽은 코드 제거**
- `'KPLT'` 시그니처를 `'UNMS'` 등으로(변경 시 기존 등록과 충돌 없음), `check-localization.py` 의 DuoIcon 분기, `waitForFirstThumbnails`, `aspectRatio`, 로컬 `build/KeyPilot.app`.
- 난이도: 하 / 우선순위: P2

**I-15. Swift 6 언어 모드 전환**
- 문제: 데이터 경쟁 미검사 (R6).
- 제안: I-5/I-6 이후 `WindowInfo` 를 Sendable 값 타입(AX 요소 분리)으로, `HotKeyCenter` 를 `@MainActor` 로, 그다음 `.v6` 전환.
- 기대 효과: 경쟁 조건을 컴파일 타임에 차단.
- 난이도: 중~상 / 우선순위: P2

**I-16. CI 추가**
- 제안: GitHub Actions macOS 러너에서 `swift build`, `swift test`, `check-localization.py`. (macOS 26 러너 가용성은 확인 필요 [추정])
- 난이도: 하 / 우선순위: P2

**I-17. 빌드 스크립트 보완**
- 유니버설 바이너리(`--arch arm64 --arch x86_64`, 지원 대상이 Apple Silicon 뿐이면 생략), 아이콘 재생성 조건을 소스 변경 시간 기준으로, Info.plist 카테고리/저작권 추가.
- 난이도: 하 / 우선순위: P2

---

## 8. 동훈 결정이 필요한 항목

### D1. 배포 방식
| 선택지 | 장점 | 단점 |
| --- | --- | --- |
| A. 소스 빌드만 유지 (현재) | 비용 0, 비공개 API 부담 최소 | 사용자 확대 불가, 권한 재허용 불편 |
| B. Developer ID + 공증 + DMG 직접 배포 | 일반 사용자 설치 가능, 비공개 API 사용 그대로 가능 | Apple Developer Program 연 $99, 릴리스 파이프라인 구축 필요 |
| C. Homebrew Cask 추가 (B 전제) | 설치·업데이트 편함, 개발자층에 잘 맞음 | B 의 모든 작업 + cask 유지 |
| D. Mac App Store | 신뢰·결제 | **불가능** — 샌드박스·비공개 API |

권장: B(필요 시 C). → I-1, I-2, I-9 가 선행 조건.

### D2. 업데이트 메커니즘
| 선택지 | 장점 | 단점 |
| --- | --- | --- |
| A. 없음, GitHub Releases 수동 | 네트워크 코드 0 유지(현재 "아무것도 전송 안 함" 메시지와 일치) | 사용자가 업데이트를 모름. OS 업데이트로 비공개 API 가 깨질 때 대응 느림 |
| B. Sparkle (EdDSA 서명 appcast) | 표준적, 빠른 핫픽스 배포 | 네트워크 접근 발생 → 프라이버시 문구 수정, 의존성 추가 |
| C. Homebrew 에 위임 | 앱 코드 변화 없음 | brew 사용자만 |

비공개 API 의존 앱은 OS 업데이트 직후 핫픽스 수요가 크므로 B 또는 C 를 권장.

### D3. 최소 macOS 버전
| 선택지 | 장점 | 단점 |
| --- | --- | --- |
| A. macOS 26 유지 | Liquid Glass 그대로, 테스트 매트릭스 최소 | 사용자 기반 제한 |
| B. macOS 14/15 로 낮추고 `if #available` 로 glass 대체 | 사용자 기반 확대 | 비공개 API·Space 동작을 OS 별로 검증해야 함(부담 큼), UI 분기 |

### D4. 썸네일 사전 캡처 정책 (성능·프라이버시 트레이드오프)
| 선택지 | 장점 | 단점 |
| --- | --- | --- |
| A. 현재: 앱 전환마다 전체 캡처 | 열 때 첫 프레임부터 실제 화면 | 상시 CPU/GPU/메모리, 상시 화면 수집 |
| B. 현재 Space 의 보이는 창만, 디바운스·저해상도 | 체감 거의 동일, 비용 큰 폭 감소 | 다른 Space 창은 첫 프레임이 아이콘/구 이미지 |
| C. 열 때만 캡처 | 비용·프라이버시 최소 | 첫 프레임이 아이콘 → 체감 저하 |
| D. 설정 토글로 사용자 선택 | 유연 | 설정 항목 증가 |

권장: B 를 기본, D 를 옵션으로. 결정 전에 계측으로 실제 비용 확인 필요.

### D5. 비공개 API 범위
| 선택지 | 장점 | 단점 |
| --- | --- | --- |
| A. 현재 유지 (다른 Space 창 포커스, 원시 이벤트 레코드) | 기능 최대 (AltTab 수준) | OS 업데이트마다 깨질 위험, 크래시 위험 |
| B. 실패 시 공개 API 폴백 + 기능 플래그로 끌 수 있게 | 깨져도 핵심 기능 유지 | 구현 비용 |
| C. 공개 API 만 | 안정성 | 다른 Space 창·정확한 포커스 등 차별 기능 상실 |

권장: B.

### D6. 번들 ID·브랜딩 정리
- `app.unmouse.Unmouse` 의 도메인(`unmouse.app`)을 소유하고 있는지, 아니면 `com.<본인 도메인>.unmouse` 등으로 바꿀지. **배포 전 결정해야 한다** — 배포 후 바꾸면 사용자 TCC 권한·UserDefaults·로그인 항목이 모두 초기화된다.

### D7. 오픈소스 라이선스
- 저장소가 GitHub 공개 원격(`origin = github.com/olennis/unmouse`)인데 **LICENSE 파일이 없다** [확인]. 라이선스가 없으면 법적으로 타인이 사용·수정·재배포할 수 없다. MIT/Apache-2.0(허용적) vs GPL-3.0(파생물 공개 강제) vs 소스 공개만(라이선스 없음) 중 선택 필요. (저장소 공개 여부 자체는 이번 리뷰에서 확인하지 않음)

---

## 부록: 확인하지 못한 것
- 실제 빌드 성공 여부, 경고 수, 바이너리 크기
- 상시 CPU/메모리/에너지 수치 (Instruments 필요)
- `open --args` 로 실행했을 때 TCC 책임 주체(S1의 실제 악용 가능성)
- `CGSSetSymbolicHotKeyEnabled` 변경의 영속 여부 (R2)
- 공증 제출 시 비공개 프레임워크 링크에 대한 Apple 반응
