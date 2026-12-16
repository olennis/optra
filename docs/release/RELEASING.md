# 배포 절차 (공증 DMG + Homebrew)

이 문서는 Optra 첫 공개 배포를 위한 준비 상태와 순서를 적는다. 2026-12-16 기준.
스크립트는 태그·업로드·GitHub 릴리스·Homebrew 제출을 하지 않는다. 그 단계는 사람이 한다.

## 현재 상태 (감사)

| 항목 | 지금 | 배포에 필요한 것 |
| --- | --- | --- |
| 앱 이름·번들 ID | Optra, `dev.dh.optra` (2026-12-17 Unmouse·`app.unmouse.Unmouse`에서 변경) | 확정 |
| 버전 | `1.0` (빌드 `1`), CHANGELOG는 `## Unreleased`만 | `MAJOR.MINOR.PATCH` 버전과 CHANGELOG 절(결정할 것 2) |
| 서명 | Apple Development, 하드닝 런타임 꺼짐, 타임스탬프 없음 | Developer ID Application + 하드닝 런타임 + 보안 타임스탬프(`release.sh`가 처리) |
| 엔타이틀먼트 | 없음 | 없음으로 충분: 손쉬운 사용·화면 녹화·이벤트 탭은 TCC 권한이고, SkyLight는 시스템 프레임워크라 라이브러리 검증에 걸리지 않음. dry-run에서 하드닝 런타임으로 실행 확인 |
| 권한 문구 | Info.plist에 사용 설명 키 없음 | 필요 없음: 손쉬운 사용·화면 녹화는 Info.plist 문구를 쓰지 않는다. 설명은 첫 실행 안내와 설정 → 권한 탭에 있음 |
| 아키텍처 | arm64 전용 | 유지하면 cask에 `depends_on arch: :arm64`(결정할 것 5) |
| 인증서 | Developer ID Application 없음 | Apple Developer 계정에서 발급(결정할 것 3) |
| 공증 자격증명 | notarytool 키체인 프로필 없음 | `xcrun notarytool store-credentials optra-notary` |
| README 설치 | 소스에서 빌드(`scripts/build-app.sh --install`)만 안내 | 배포 후 DMG·Homebrew 설치 안내 추가(아래 "배포" 5) |

## 준비 (한 번만)

1. **Developer ID Application 인증서**: Xcode → Settings → Accounts → Manage Certificates → `+` → Developer ID Application. 계정 소유자(Account Holder) 권한이 필요하다.
2. **공증 자격증명**: [appleid.apple.com](https://appleid.apple.com)에서 앱 전용 암호를 만들고 키체인에 저장한다. 값은 키체인에만 두고 저장소·터미널 기록에 남기지 않는다.
   ```sh
   xcrun notarytool store-credentials optra-notary --apple-id <Apple ID> --team-id <팀 ID>
   # 암호는 프롬프트에서 입력
   ```
   다른 이름을 쓰면 `NOTARY_PROFILE=<이름>`으로 넘긴다.
3. **Homebrew tap**: GitHub에 `olennis/homebrew-tap` 저장소를 만든다(비어 있어도 됨).

## 연습 (자격증명 없이)

```sh
scripts/release.sh --dry-run
```

- 릴리스 빌드 → 있는 인증서(Apple Development) 또는 ad-hoc으로 하드닝 런타임 서명 → DMG → 마운트 검증까지 실제로 한다.
- 공증·스테이플은 실행할 명령만 보여 준다.
- 결과는 `build/release/Optra-<version>-dryrun.dmg`. **공증되지 않았으므로 배포용이 아니다.** 다른 Mac에서는 Gatekeeper가 막는다.

## 배포

1. `Resources/Info.plist`의 `CFBundleShortVersionString`·`CFBundleVersion`을 올리고, CHANGELOG의 `## Unreleased`를 `## <version> — YYYY-MM-DD`로 바꿔 커밋한다.
2. `scripts/release.sh` (dry-run 없이). 단계별로 멈추는 조건:
   - 버전이 `MAJOR.MINOR.PATCH`가 아니거나 CHANGELOG에 그 절이 없으면
   - 커밋하지 않은 변경이 있으면(`ALLOW_DIRTY=1`로 무시)
   - Developer ID Application 인증서나 notarytool 프로필이 없으면
   - 릴리스 바이너리에 개발용 명령(`--demo` 등)이 들어 있으면
   - 서명 검증 실패, 하드닝 런타임 꺼짐, 공증 결과가 Accepted가 아니면
   - DMG 안 앱이 Gatekeeper에서 "Notarized Developer ID"로 인정되지 않으면
3. 다른 Mac(또는 새 사용자 계정)에서 DMG를 내려받아 열고, 경고 없이 실행되는지 확인한다.
4. 태그와 GitHub 릴리스:
   ```sh
   git tag v<version> && git push origin v<version>
   gh release create v<version> build/release/Optra-<version>.dmg \
     --title "Optra <version>" --notes-file <docs/release/release-notes-draft.md를 채운 파일>
   ```
5. README "Installation"에 DMG 다운로드와 `brew install --cask olennis/tap/optra`를 소스 빌드 위에 추가한다.
6. Homebrew: `docs/release/optra.rb`의 `version`과 `sha256`(`build/release/*.dmg.sha256`)을 채워 tap 저장소 `Casks/optra.rb`로 올리고 확인한다.
   ```sh
   brew audit --cask --new olennis/tap/optra
   brew install --cask olennis/tap/optra
   ```

## 결정할 것

1. ~~번들 ID~~: `dev.dh.optra`로 확정(Pholio `dev.dh.pholio`와 같은 패턴). 아래 "Unmouse에서 옮겨 올 때" 참고.
2. **첫 공개 버전**: 커밋 제목은 `release v1.0.0`~`v1.0.12`로 번호가 매겨져 있지만 태그는 없고, 앱은 `1.0 (1)`이다.
3. **Developer ID 인증서와 공증 자격증명** 준비.
4. **실기기 확인**: 선택 화면을 연 채 트랙패드 좌우 스와이프가 막히는지(내장·Magic Trackpad), 닫으면 다시 되는지.
5. **아키텍처**: arm64 전용 유지 / Intel 포함 유니버설(`swift build --arch arm64 --arch x86_64`, 별도 검증 필요).

## Unmouse에서 옮겨 올 때

앱 이름이 Unmouse → Optra, 번들 ID가 `app.unmouse.Unmouse` → `dev.dh.optra`로 바뀌었다(2026-12-17).

- **설정**: 첫 실행 때 `LegacyDefaultsMigration`(Sources/Optra/Policies.swift)이 옛 도메인 `app.unmouse.Unmouse`의 값을 새 도메인에 한 번 복사한다. 새 도메인에 이미 있는 값은 덮어쓰지 않고, 옛 도메인은 건드리지 않는다. 끝나면 `migratedFromLegacyDomain = 1`이 남는다.
- **권한은 옮겨지지 않는다**: 손쉬운 사용·화면 녹화 권한은 번들 ID(서명 요건)에 묶여 있어 Optra를 새 앱으로 보고 다시 허용해야 한다. 옛 Unmouse 항목은 시스템 설정에서 지워도 된다.
- **로그인 시 자동 실행**은 시스템 로그인 항목이라 옮겨지지 않는다. 쓰던 사람은 설정 → 일반에서 다시 켠다.
- **두 앱을 함께 켜지 않는다**: 같은 단축키를 잡으려 해서 한쪽이 등록에 실패한다. Optra를 설치하면 `/Applications/Unmouse.app`을 끄고 지운다.
- 로그 subsystem은 `dev.dh.optra`, 단축키 시그니처는 `'OPTR'`.
- GitHub 저장소(`olennis/unmouse`)와 로컬 폴더 이름은 아직 바꾸지 않았다. 바꾸면 cask의 `url`·`homepage`, README의 `git clone` 줄, 릴리스 노트의 CHANGELOG 링크를 같이 고친다.
