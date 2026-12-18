# Optra

A macOS menu bar app that lets you use your Mac with the keyboard alone.
Switching windows, clicking, scrolling — the three moments your hand used to reach for the mouse each become a single shortcut.

| Feature | Default shortcut | What it does |
| --- | --- | --- |
| Window switcher | `⌥Tab` | Lays out every open window on one screen and jumps to one with a single letter |
| Next display | ``⌥` `` | Opens the window switcher on the next display (moves to the next display if it is already open) |
| Previous / next desktop | `⌃⌘←` / `⌃⌘→` | Moves to the desktop (Space) on the left / right, like a three-finger swipe on the trackpad |
| Click hints | `⌥F` | Labels buttons, links, and text fields with letters; type the letters to click |
| Keyboard scroll | `⌥J` | Scrolls the area you are looking at with `J` `K` `D` `U` |

All of these shortcuts can be changed in Settings.

> Optra was called **Unmouse** before. See [Coming from Unmouse](#coming-from-unmouse).

![Window switcher — open windows laid out as previews, each labeled with a letter](docs/images/switcher.png)

## Window switcher — `⌥Tab`

Shows the windows on the desktop you are on as previews. Press the letter on a preview to jump straight to that window. To include windows from your other desktops, turn on “Include windows on other desktops” in Settings. While the switcher is open, swiping left or right on the trackpad doesn't move to another desktop, so a stray swipe can't pull the desktop out from under it (turn off “Block desktop swipes in the switcher” in Settings → General to allow it). To move on purpose, press `⌃⌘←` / `⌃⌘→`: the switcher folds away while macOS slides to that desktop, then opens again on that desktop's windows. Swipes up and down (Mission Control, App Exposé) and two-finger page swipes still work.

With more than one display, the switcher opens on the display you are working on and shows only that display's windows. Press `` ` `` to move to the next display (`` ⇧` `` for the previous one). From anywhere, ``⌥` `` opens the switcher straight on the next display with its front window selected, so `Space` moves your focus there.

In the screenshot above (with other desktops included), pressing `S` jumps to Terminal, and `F` jumps to Calendar on another desktop. Minimized windows are shown too.

Letters are given out from the home row each time the switcher opens. To give each app the same letter every time, turn on “Use the same letter for each app” in Settings → General (off by default): an app gets the first letter of its name when it is free, then another letter of its name, then a free letter from the home row. Only an app's front window gets its letter; its other windows get free home-row letters. If two apps want the same letter, the one that got it first keeps it, and the other shows a stand-in letter with a dashed border.

Press `/` and type to filter by app name or window title.

![Window search — typing "un" narrows the list down to two windows](docs/images/search.png)

| Key | Action |
| --- | --- |
| `⌥Tab` | Open · while open, move to the next window |
| `A` … `Z` | Jump to the window with that letter on its preview |
| `←` `↑` `↓` `→` | Move the selection (`Tab` / `⇧Tab` also work) |
| `Space` | Go to the selected window (`↩` also works) |
| `/` | Search by app name or window title (press `↩` to select while searching) |
| `` ` `` | Show the windows on the next display (`` ⇧` `` for the previous one) |
| `⌘,` | Open Settings |
| `esc` | Close |

## Click hints — `⌥F`

Labels every button, link, and text field in the window you are using with letters. Type those letters to click that spot.

![Click hints — toolbar buttons, sidebar items, buttons, and links each labeled with a letter](docs/images/hints.png)

In the screenshot above, pressing `Y` clicks the blue "Try it now" button, and `T` clicks the "Keyboard scroll" item in the sidebar.

| Key | Action |
| --- | --- |
| `⌥F` | Show hints |
| `A` … `Z` | Type the letters shown to click that spot |
| `⇧` + last letter | Right-click |
| `⌘` + last letter | `⌘`-click (open in a new tab, etc.) |
| `⌫` | Delete one letter |
| `esc` | Cancel |

In some apps, such as Chrome, fewer web page elements may be labeled the first time. If that happens, press the shortcut once more.

## Keyboard scroll — `⌥J`

Turning on scroll mode moves the pointer to the center of the scrollable area, and the keys below scroll it.

![Keyboard scroll — the content area to be scrolled is outlined](docs/images/scroll.png)

The outline marks the area being scrolled. Press `Tab` to move over to the sidebar.
When you leave scroll mode, the pointer goes back to where it was, unless you moved the mouse in the meantime.

| Key | Action |
| --- | --- |
| `⌥J` | Turn scroll mode on / off |
| `J` `K` | Scroll down / up (`↓` `↑` also work; hold to keep scrolling) |
| `D` `U` | Half a page down / up (`Space` scrolls one page down) |
| `G` `G` | Jump to the top |
| `⇧G` | Jump to the bottom |
| `H` `L` | Scroll left / right |
| `Tab` | Switch the area being scrolled (sidebar ↔ content, etc.) |
| `esc` | Exit |

## Settings

<img src="docs/images/settings.png" width="420" alt="Optra settings window — the Shortcuts tab, where each feature can be turned on or off and its shortcut changed">

Open the settings window from **Settings…** (**설정…** in Korean) in the menu bar icon's menu, or by launching Optra again from Spotlight while it is already running. You don't need the mouse inside the settings window either.

Settings has four tabs in its toolbar. Press `⌘⇧[` / `⌘⇧]` to move to the previous / next tab, and `esc` or `⌘W` to close the window.

| Tab | What's there | Keys while the tab is shown |
| --- | --- | --- |
| General | Version, launch at login, menu bar icon, window switcher options (other desktops, minimized windows, same letter for each app, block desktop swipes), click hint size (Small / Medium / Large), Show Welcome Again, Quit | |
| Shortcuts | Turn the window switcher, click hints, and keyboard scroll on or off, and change every shortcut | `⌘R` / `⌘S` / `⌘[` / `⌘]` / `⌘E` / `⌘D`, then type a new shortcut, for the window switcher / next display / previous desktop / next desktop / click hints / keyboard scroll |
| Permissions | Accessibility and Screen Recording, with a Relaunch button after allowing Screen Recording | `⌘1` / `⌘2` open the System Settings pane for each permission, `⌘3` relaunches |
| Key Guide | The keys you can use inside the window switcher, click hints, and keyboard scroll | |

- Turning a feature off releases its shortcut so other apps can use it, and hides it from the menu bar menu. Turning the window switcher off also turns off the next display shortcut.
- If you set an `⌥` + letter shortcut that your keyboard layout uses to type a character (such as `@`), Settings points it out under that shortcut. The default shortcuts stay as they are.
- If you hide the menu bar icon, Optra keeps running and its shortcuts still work. Launch Optra again from Spotlight to open Settings.

## Permissions

On first launch, a small welcome window lists the three features with their shortcuts and asks for Accessibility permission; **Allow Accessibility** opens the Permissions tab of Settings, and once it is allowed the button becomes **Press ⌥Tab to Try**. If the permission is already allowed, a short message with your shortcuts appears at the bottom of the screen instead. People upgrading from an earlier version don't see either. Reopen it any time from Settings → General → **Show Welcome Again**.

| Permission | Used for | Without it |
| --- | --- | --- |
| Accessibility | Click hints, keyboard scroll, windows on other desktops, minimized windows, window titles, and holding back desktop swipes while the switcher is open | Click hints and scrolling are unavailable, and the switcher shows only the windows on the current screen |
| Screen & System Audio Recording | Window preview images | App icons are shown instead of previews |

After you grant the screen recording permission, relaunch Optra for it to take effect. Screen contents never leave your Mac.

To hold back desktop swipes, Optra uses its Accessibility permission to watch trackpad gesture events — and only those: no keystrokes, pointer movement, or scrolling. It does so only while the window switcher is open and drops only left/right desktop swipes. Optra does not ask for Input Monitoring. Without Accessibility permission, or with the option turned off, a swipe moves to the next desktop and the switcher follows.

## Installation

Requires macOS 26 or later and a Swift 6 toolchain (Xcode 26).

```sh
git clone https://github.com/olennis/optra.git
cd optra
scripts/build-app.sh --install --run
```

- With no arguments, the script only builds `build/Optra.app`.
- `--install` copies it to `/Applications/Optra.app`, and `--run` launches the built app.
- If you have a code signing certificate (Apple Development or Developer ID), the app is signed with it and keeps its permissions across rebuilds. Without one it is ad-hoc signed, so you have to grant the permissions again after every build. Set the `CODESIGN_IDENTITY` environment variable to choose a certificate.

### Coming from Unmouse

Optra is the new name of Unmouse, and its bundle identifier changed from `app.unmouse.Unmouse` to `dev.dh.optra`.

- **Settings carry over.** On its first launch Optra copies your Unmouse settings (shortcuts, options, letters) once. It never changes or deletes the Unmouse settings.
- **Permissions do not.** macOS treats Optra as a new app, so allow it again under System Settings → Privacy & Security → **Accessibility** and **Screen & System Audio Recording**. You can remove the old Unmouse entries there.
- **Launch at login** has to be turned on again in Settings → General if you used it.
- Quit and delete `/Applications/Unmouse.app` so the two apps don't fight over the same shortcuts.

## Good to know

- Optra uses a private framework (SkyLight) to bring windows on other desktops to the front. Its behavior may change with macOS updates, and the app cannot be distributed on the Mac App Store.
- Only one of the window switcher, click hints, and keyboard scroll can be active at a time.
- Holding back desktop swipes relies on undocumented details of trackpad gesture events. If a macOS update changes them, swipes are simply not held back (anything Optra can't recognize is let through), and the switcher follows the desktop as before.
- While the window switcher is closed, Optra keeps previews ready by capturing only the windows on the desktop you are on, shortly after you switch apps. Windows on other desktops show how they last looked, or their app icon.
- When something can't run, a short message appears at the bottom of the screen for a moment instead of nothing happening — for example when no clickable elements or no window to scroll are found, or when click hints or keyboard scroll are pressed while the window switcher is open. Searching for click targets that takes longer than a quarter second shows “Finding places to click…”. VoiceOver reads these messages aloud.
- If a feature that is turned on needs Accessibility permission, or a shortcut could not be registered, the menu bar icon shows a small “!” and the top of its menu says why, with a button to open the right Settings tab.
- With **Reduce motion** turned on in System Settings → Accessibility → Display, the window switcher fades in and out in place instead of flying the windows into position.
- Diagnostics go to the unified log without window titles or typed keys: `log stream --predicate 'subsystem == "dev.dh.optra"'`.

## Regenerating the screenshots

The screenshots in this document are not real screen captures: they are the app's actual UI rendered on top of mock windows. You can regenerate them without granting any permissions.

```sh
swift build                                                    # developer modes such as --demo exist only in debug builds
.build/debug/Optra --demo docs/images -AppleLanguages '(en)' # switcher, search, click hints, scroll, settings (Shortcuts tab)
sips -Z 1728 docs/images/{switcher,search,hints,scroll}.png    # on a Retina display, scale the full-screen shots back to 1728 px wide
```

## Tests

```sh
swift test                                    # unit tests for layout, hint labels, shortcut checks, and settings defaults
```

## Interface language

The app follows your Mac’s preferred language and supports English and Korean. Other languages fall back to English. You can also choose a language for this app in **System Settings → General → Language & Region → Applications**. Relaunch the app after changing its language.

To verify the localization resources and language selection after a release build:

```sh
python3 scripts/check-localization.py
```

See [CHANGELOG.md](CHANGELOG.md) for changes.

## Versioning

The version is kept in one place: `Resources/Info.plist` (`CFBundleShortVersionString` is the version people see, `CFBundleVersion` is the build number). Settings → General shows it as “Version 1.0 (1)”; builds run straight from `swift build` show “Development build”.

Versions follow [Semantic Versioning](https://semver.org): `MAJOR.MINOR.PATCH`, where `1.0` means `1.0.0`.

- **PATCH** for fixes that change no behavior people rely on, **MINOR** for new features or changed defaults that keep existing settings working, **MAJOR** when existing settings or shortcuts stop carrying over.
- `CFBundleVersion` goes up by one with every build that is handed out.
- Changes collect under `## Unreleased` in the changelog. The next release candidate is written there as `## Unreleased (next: 1.1.0)` once it is decided, and becomes `## 1.1.0 — YYYY-MM-DD` with the matching `Info.plist` change and a `v1.1.0` tag when it is released.

## License

Optra is released under the [MIT License](LICENSE).
