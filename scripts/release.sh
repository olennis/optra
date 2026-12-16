#!/bin/bash
# Optra 배포용 DMG를 만든다: 릴리스 빌드 → Developer ID 서명 → DMG → 공증 → 스테이플 → 검증.
#
#   scripts/release.sh --dry-run   자격증명 없이 전 과정을 연습한다(공증·스테이플은 건너뜀).
#                                  서명은 있는 인증서(Apple Development) 또는 ad-hoc으로 하고,
#                                  결과 파일 이름에 -dryrun 이 붙는다. 배포용이 아니다.
#   scripts/release.sh             실제 배포용. Developer ID Application 인증서와
#                                  notarytool 키체인 프로필이 있어야 한다.
#
# 환경 변수
#   DEVELOPER_ID      서명 인증서 이름 또는 SHA-1. 없으면 키체인의 "Developer ID Application" 첫 번째.
#   NOTARY_PROFILE    notarytool 키체인 프로필 이름(기본: optra-notary).
#                     만들기: xcrun notarytool store-credentials optra-notary --apple-id … --team-id …
#   ALLOW_DIRTY=1     커밋하지 않은 변경이 있어도 진행(dry-run은 항상 허용).
#
# 태그·업로드·GitHub 릴리스·Homebrew 제출은 하지 않는다. 결과물: build/release/
# 인증서·팀 ID·자격증명 값은 출력하지 않는다.
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
        *) echo "알 수 없는 인자: $arg" >&2; exit 2 ;;
    esac
done

APP_NAME="Optra"
PLIST="Resources/Info.plist"
OUT="build/release"
NOTARY_PROFILE="${NOTARY_PROFILE:-optra-notary}"
ENTITLEMENTS="Resources/Optra.entitlements"   # 있으면 사용(지금은 필요한 엔타이틀먼트 없음)

step() { printf '\n==> %s\n' "$*"; }
fail() { printf '중단: %s\n' "$*" >&2; exit 1; }
skip() { printf '    (dry-run 건너뜀) %s\n' "$*"; }

# ---------------------------------------------------------------- 0. 사전 점검
step "0/6 사전 점검"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
echo "    $APP_NAME $VERSION ($BUILD), $BUNDLE_ID"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
    [ $DRY_RUN = 1 ] && echo "    경고: 버전 '$VERSION' 이 MAJOR.MINOR.PATCH 형식이 아님(배포 전에 정해야 함)" \
                     || fail "버전 '$VERSION' 이 MAJOR.MINOR.PATCH 형식이 아님"; }
grep -qE "^## \[?$VERSION\]?( |$)" CHANGELOG.md || {
    [ $DRY_RUN = 1 ] && echo "    경고: CHANGELOG.md 에 '## $VERSION' 절이 없음" \
                     || fail "CHANGELOG.md 에 '## $VERSION' 절이 없음"; }
if [ -n "$(git status --porcelain)" ]; then
    if [ $DRY_RUN = 1 ] || [ "${ALLOW_DIRTY:-0}" = 1 ]; then echo "    경고: 커밋하지 않은 변경이 있음"
    else fail "커밋하지 않은 변경이 있음(ALLOW_DIRTY=1 로 무시 가능)"; fi
fi
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
    echo "    참고: 태그 v$VERSION 이 이미 있음(이 스크립트는 태그를 만들지 않음)"
fi

# 서명 인증서 고르기
if [ -n "${DEVELOPER_ID:-}" ]; then
    IDENTITY="$DEVELOPER_ID"
else
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Developer ID Application/ {print $2; exit}')"
fi
if [ -z "$IDENTITY" ]; then
    if [ $DRY_RUN = 1 ]; then
        IDENTITY="$(security find-identity -v -p codesigning | awk '/"Apple Development/ {print $2; exit}')"
        IDENTITY_KIND="${IDENTITY:+Apple Development(대체)}"
        IDENTITY="${IDENTITY:--}"; IDENTITY_KIND="${IDENTITY_KIND:-ad-hoc(대체)}"
        echo "    Developer ID Application 인증서 없음 → $IDENTITY_KIND 로 서명 연습"
    else
        fail "Developer ID Application 인증서가 키체인에 없음(DEVELOPER_ID 로 지정 가능)"
    fi
else
    IDENTITY_KIND="Developer ID Application"
    echo "    서명 인증서: $IDENTITY_KIND"
fi

if [ $DRY_RUN = 0 ]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || fail "notarytool 프로필 '$NOTARY_PROFILE' 을 쓸 수 없음(store-credentials 로 만들기)"
    echo "    공증 프로필: $NOTARY_PROFILE (확인됨)"
else
    if security find-generic-password -s com.apple.gke.notary.tool >/dev/null 2>&1; then
        echo "    notarytool 키체인 항목: 있음"
    else
        echo "    notarytool 키체인 항목: 없음(실제 배포 전에 store-credentials 필요)"
    fi
fi

SUFFIX=""; [ $DRY_RUN = 1 ] && SUFFIX="-dryrun"
DMG="$OUT/$APP_NAME-$VERSION$SUFFIX.dmg"
APP="$OUT/$APP_NAME.app"

# ---------------------------------------------------------------- 1. 릴리스 빌드
step "1/6 릴리스 빌드"
scripts/build-app.sh >/dev/null    # build/Optra.app (개발 서명은 아래에서 덮어씀)
rm -rf "$OUT"; mkdir -p "$OUT"
ditto build/Optra.app "$APP"
for s in --log-gestures --demo --snapshot --dump-hints --test-desktop --measure-idle; do
    ! grep -aq -- "$s" "$APP/Contents/MacOS/$APP_NAME" || fail "릴리스 바이너리에 개발용 명령 '$s' 가 들어 있음"
done
echo "    $(lipo -archs "$APP/Contents/MacOS/$APP_NAME"), 개발용 명령 없음"

# ---------------------------------------------------------------- 2. 서명(하드닝 런타임)
step "2/6 서명: $IDENTITY_KIND, 하드닝 런타임"
# 보안 타임스탬프는 공증에 필요하다. dry-run은 타임스탬프 서버에 접속하지 않는다.
TIMESTAMP="--timestamp=none"; [ $DRY_RUN = 0 ] && TIMESTAMP="--timestamp"
SIGN_ARGS=(--force --options runtime "$TIMESTAMP" --sign "$IDENTITY")
[ -f "$ENTITLEMENTS" ] && SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP" || fail "앱 서명 검증 실패"
SIGN_INFO="$(codesign -dv "$APP" 2>&1)"
[[ "$SIGN_INFO" =~ flags=0x[0-9a-f]+\([^\)]*runtime ]] || fail "하드닝 런타임이 켜지지 않음"
echo "    서명 검증 통과, 하드닝 런타임 켜짐"

# ---------------------------------------------------------------- 3. DMG
step "3/6 DMG 만들기"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
codesign --force "$TIMESTAMP" --sign "$IDENTITY" "$DMG"
codesign --verify "$DMG" || fail "DMG 서명 검증 실패"
echo "    $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"

# ---------------------------------------------------------------- 4. 공증
step "4/6 공증"
if [ $DRY_RUN = 1 ]; then
    skip "xcrun notarytool submit \"$DMG\" --keychain-profile \"$NOTARY_PROFILE\" --wait"
else
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$OUT/notary.plist"
    STATUS="$(/usr/libexec/PlistBuddy -c 'Print :status' "$OUT/notary.plist")"
    [ "$STATUS" = "Accepted" ] || fail "공증 결과: $STATUS (xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE 로 확인)"
    echo "    공증 통과"
fi

# ---------------------------------------------------------------- 5. 스테이플
step "5/6 스테이플"
if [ $DRY_RUN = 1 ]; then
    skip "xcrun stapler staple \"$DMG\" && xcrun stapler validate \"$DMG\""
else
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi

# ---------------------------------------------------------------- 6. 검증
step "6/6 검증"
MNT="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MNT" "$DMG"
detach() { hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$STAGE"; }
trap detach EXIT
[ -d "$MNT/$APP_NAME.app" ] && [ -L "$MNT/Applications" ] || fail "DMG 안에 앱 또는 Applications 바로가기가 없음"
codesign --verify --deep --strict "$MNT/$APP_NAME.app" || fail "DMG 안 앱의 서명 검증 실패"
echo "    마운트 OK: $APP_NAME.app + Applications 바로가기, 서명 유효"
if [ $DRY_RUN = 1 ]; then
    if spctl -a -t exec "$MNT/$APP_NAME.app" 2>/dev/null; then
        echo "    Gatekeeper: 통과(예상 밖 — 확인 필요)"
    else
        echo "    Gatekeeper: 거부(예상대로 — 공증 전이라 다른 Mac에서는 열리지 않음)"
    fi
else
    GK="$(spctl -a -t exec -vv "$MNT/$APP_NAME.app" 2>&1 || true)"
    [[ "$GK" == *"source=Notarized Developer ID"* ]] || fail "Gatekeeper가 앱을 공증된 Developer ID로 인정하지 않음"
    spctl -a -t open --context context:primary-signature "$DMG" || fail "Gatekeeper가 DMG를 거부"
    echo "    Gatekeeper: 공증된 Developer ID로 통과"
fi

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "$SHA  $(basename "$DMG")" > "$DMG.sha256"
step "완료"
echo "    $DMG"
echo "    sha256 $SHA"
if [ $DRY_RUN = 1 ]; then
    echo "    ※ dry-run 결과물: 공증되지 않았으므로 배포하지 마세요."
else
    echo "    다음: docs/release/RELEASING.md 의 '배포' 절(태그·GitHub 릴리스·Homebrew)"
fi
