# Homebrew cask 초안 — 아직 제출하지 않는다.
# 놓을 곳(추천): 개인 tap 저장소 olennis/homebrew-tap 의 Casks/optra.rb
#   설치: brew install --cask olennis/tap/optra
# 공식 homebrew/cask 는 공증된 앱만 받고 저장소 인지도 기준도 있어, 개인 tap 으로 먼저 낸다.
#
# 배포할 때 바꿀 것:
#   version  — Resources/Info.plist 의 CFBundleShortVersionString
#   sha256   — scripts/release.sh 가 만든 build/release/Optra-<version>.dmg.sha256
#   url/homepage — GitHub 저장소 이름을 optra 로 바꾸면 같이 바꾼다(지금은 olennis/unmouse).
cask "optra" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/olennis/unmouse/releases/download/v#{version}/Optra-#{version}.dmg"
  name "Optra"
  desc "Switch windows, click and scroll from the keyboard"
  homepage "https://github.com/olennis/unmouse"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64 # 지금 빌드는 arm64 전용. 유니버설로 만들면 이 줄을 지운다.
  depends_on macos: ">= :tahoe"

  app "Optra.app"

  uninstall quit: "dev.dh.optra"

  zap trash: "~/Library/Preferences/dev.dh.optra.plist"

  caveats <<~EOS
    Optra needs Accessibility permission for click hints, keyboard scroll and
    switching desktops, and Screen Recording for window previews. It asks on first
    launch; you can change them in System Settings → Privacy & Security.
  EOS
end
