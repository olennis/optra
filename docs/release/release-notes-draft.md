# GitHub 릴리스 노트 초안

> 아직 공개하지 않는다. `<version>`과 날짜, 다운로드 해시는 배포할 때 채운다.
> 내용은 CHANGELOG.md `## Unreleased`에서 사람이 체감하는 것만 골랐다. 영어(저장소 기본 언어)로 쓴다.

---

**Release title:** Optra `<version>`

Optra is a menu bar app that lets you switch windows, click, and scroll without a mouse. This is the first public release.

### Download

- **Optra-`<version>`.dmg** — signed with Developer ID and notarized by Apple. Open it and drag Optra to Applications.
- Homebrew: `brew install --cask olennis/tap/optra`
- Requires macOS 26 (Tahoe) or later on Apple silicon.

### What it does

- **Window switcher — `⌥Tab`**: every window on the current desktop as a live preview with a letter. Type to search, press a letter to jump. `⌃⌘←` / `⌃⌘→` move between desktops; with several displays, `` ⌥` `` moves to the next display.
- **Click hints — `⌥F`**: letters on every clickable element in the front window; type one to click it.
- **Keyboard scroll — `⌥J`**: scroll the area under focus with the keyboard.

### Highlights

- A welcome window on first launch explains the shortcuts and why Accessibility permission is needed. Launch at login is off unless you turn it on.
- While the window switcher is open, trackpad swipes left and right no longer move to another desktop (Settings → General, on by default). Optra does not ask for Input Monitoring.
- Settings has General, Shortcuts, Permissions, and Key Guide tabs. Each feature can be turned off, which frees its shortcut.
- Short messages explain when nothing happens, and the menu bar icon shows a “!” when a feature needs a permission.
- VoiceOver labels, Reduce Motion support, and English and Korean interface.

### Permissions

| Permission | Used for |
| --- | --- |
| Accessibility | Click hints, keyboard scroll, switching desktops, windows on other desktops |
| Screen & System Audio Recording | Window previews (app icons are shown without it) |

Screen contents never leave your Mac. Diagnostics go to the unified log without window titles or typed keys.

### Good to know

- Optra uses a private macOS framework (SkyLight) to bring windows on other desktops forward, so it is not on the Mac App Store and a macOS update may change how that works.
- Holding back desktop swipes relies on undocumented trackpad events; if a macOS update changes them, swipes simply go through.

**SHA-256** (`Optra-<version>.dmg`): `<sha256>`

Full list of changes: [CHANGELOG.md](https://github.com/olennis/unmouse/blob/v<version>/CHANGELOG.md)
