# Changelog

Versions follow Semantic Versioning; the version lives in `Resources/Info.plist`. See “Versioning” in the README.

## Unreleased

- Overlays follow Accessibility → Display settings. With Reduce transparency, the window switcher background turns a nearly solid dark and the search bar, key bars, and messages use solid capsules instead of glass. With Increase contrast, labels, letter badges, and key caps get solid white borders and hint text is full white. Window names in the switcher now sit on a dark capsule so they stay readable on bright wallpapers.
- Click hint letters are larger by default (14 pt, was 12 pt). Choose Small, Medium, or Large in Settings → General → Click Hints; badges that would overlap, such as on a window's close/minimize/zoom buttons, are moved apart.
- The blue outline of the selected window and the scroll area keeps its color (#3350EB) and gets a thin white outer edge so it stays visible over dark apps.
- With Reduce motion turned on, windows no longer slide or shrink when the switcher's window list updates or the desktop changes.
- The switcher opens and closes with the same non-bouncing spring. Pressing the shortcut while it is closing opens it again instead of being ignored; pressing the click hints shortcut while it is still finding places cancels it.
- Typing a letter that matches no click hint, or a key keyboard scroll doesn't use, briefly brightens the hint badges or the key bar instead of doing nothing.
- Letter ranges read “A – Z” everywhere; the switcher shows “0 – 9” too when it uses numbers. The keyboard scroll bar now lists `H` / `L` for sideways scrolling, and key bar descriptions are brighter.
- Settings → Shortcuts shows the key that changes each shortcut (for example “⌘R to change”) under its name. **Quit Optra** moved to its own section at the bottom of General.

- Unmouse is now called **Optra**, with a new bundle identifier (`dev.dh.optra`, was `app.unmouse.Unmouse`) and an app icon that shows an O instead of a U. On first launch Optra copies your Unmouse settings once; Accessibility and Screen Recording permissions must be allowed again because macOS sees a new app. Diagnostics are now under the unified log subsystem `dev.dh.optra`.
- While the window switcher is open, swiping left or right on the trackpad no longer moves to another desktop. Swipes up and down and two-finger page swipes still work, and `⌃⌘←` / `⌃⌘→` still move desktops. Turn it off with “Block desktop swipes in the switcher” in Settings → General (on by default). It uses the existing Accessibility permission to watch trackpad gesture events only while the switcher is open; Unmouse does not ask for Input Monitoring.
- First launch shows a small welcome window with the three features, their shortcuts, and why Accessibility permission is needed. **Allow Accessibility** opens Settings → Permissions; once allowed, the button becomes **Press ⌥Tab to Try**. It also has a “Launch at login” checkbox, off by default; Unmouse is added to login items only if you check it. If the permission is already allowed, a four-second message with your shortcuts appears instead. Existing users don't see either, and Settings → General → **Show Welcome Again** reopens it.
- New option “Use the same letter for each app” in Settings → General (off by default): each app keeps its letter in the window switcher, starting with the first letter of its name. A letter shown with a dashed border is a stand-in because another app already has that letter.
- Short messages at the bottom of the screen explain when nothing happens: no clickable elements, no window to scroll, or click hints / keyboard scroll pressed while the window switcher is open. A slow search for click targets shows “Finding places to click…”. VoiceOver reads them aloud.
- The menu bar icon shows a “!” when a feature that is on needs Accessibility permission or a shortcut could not be registered, and the menu says why at the top with a button to open Settings.
- VoiceOver reads each window in the switcher as app, title, letter, and desktop, and announces how many click hints appeared.
- With Reduce motion turned on, the window switcher fades in and out instead of moving the windows, and other highlights change without sliding.
- Menu bar menu shortcuts are shown right-aligned like other Mac menus, and VoiceOver reads them as keys.
- Korean text is tidied: particles attach to names and keys (for example “Unmouse를”), and “창” is used for windows throughout.
- Settings → General shows the version number.
- Click hints no longer leave Chrome and other Chromium browsers in enhanced accessibility mode, which could make their windows animate oddly.
- Desktop switching shortcuts no longer leave the macOS “Move left/right a space” shortcut turned on when pressed quickly in a row or if Unmouse quits unexpectedly.
- Fixed a possible crash when macOS returns no desktop (Space) information.
- Settings is split into toolbar tabs: General, Shortcuts, Permissions, and Key Guide. Move between them with `⌘⇧[` / `⌘⇧]`, and close the window with `esc` or `⌘W`. The window fits each tab's height and remembers the last tab; it opens on Permissions when a feature needs a permission.
- The window switcher, click hints, and keyboard scroll can each be turned off in Settings → Shortcuts. A feature that is off releases its shortcut for other apps, disappears from the menu bar menu, and no longer opens Settings at launch for permissions.
- Settings points out when a new `⌥` shortcut is used by your keyboard layout to type a character such as `@`, or an accent. Shortcuts that could not be registered at launch are each shown on their own row.
- Leaving keyboard scroll mode puts the pointer back where it was, unless you moved the mouse while scrolling.
- While the window switcher is closed, Unmouse captures previews less often: only windows on the current desktop, once things settle after switching apps, and the wallpaper only when the desktop or displays change. Window list updates no longer run more than once at a time.
- Unmouse writes diagnostics to the unified log (subsystem `app.unmouse.Unmouse`) without window titles or typed keys.
- Added unit tests (`swift test`).
- The README screenshots of the window switcher, search, and keyboard scroll show the Unmouse blue highlight, and the settings screenshot shows the new Shortcuts tab.
- Settings explains what Accessibility permission is for (click hints, keyboard scroll, switching desktops, and windows on other desktops), and shows a banner at the top saying which feature needs it when a shortcut could not run without it.
- After allowing Screen Recording, a Relaunch button (`⌘3`) in Settings restarts Unmouse so window previews take effect.
- The Settings header now describes all three features: switching windows, clicking, and scrolling from the keyboard.
- Selection highlights now use Unmouse blue (#3350EB, from the app icon) instead of the system accent color: the selected window's border and name label in the window switcher, and the outline of the area being scrolled. The name label has white text, so it stays readable whatever accent color is set, including yellow and green.
- Added an Edit menu so `⌘X` / `⌘C` / `⌘V` / `⌘A` / `⌘Z` work in the window switcher's search field.
- Developer command-line modes (`--snapshot`, `--demo`, `--dump-hints`, `--test-desktop`, `--dump-wallpaper`) are only built into debug builds.
- Unmouse is released under the MIT License.
- Moving to another desktop while the window switcher is open with `⌃⌘←` / `⌃⌘→` (or a trackpad swipe when “Block desktop swipes in the switcher” is off) keeps the switcher open: it folds back onto the real windows, macOS slides to the new desktop as usual, and the switcher opens again on that desktop's windows. Closing it there with `esc` keeps you on the new desktop.
- The window switcher now shows only the windows on the current desktop by default. Turn on “Include windows on other desktops” in Settings to see every desktop again.
- New global shortcuts `⌃⌘←` / `⌃⌘→` (change them in Settings with `⌘[` / `⌘]`) move to the desktop on the left / right, like a three-finger swipe. They press the macOS “Move left/right a space” shortcut for you, using whatever keys it is set to, and work even when that shortcut is turned off. Requires Accessibility permission.
- New global shortcut ``⌥` `` (changeable in Settings with `⌘S`) opens the window switcher on the next display, or moves it to the next display when it is already open.
- With multiple displays, the window switcher shows only the windows on the display you are working on. Press `` ` `` (or `` ⇧` ``) while it is open to move to the next (or previous) display.
- Fixed a crash when turning the menu bar icon on or off in Settings, which quit Unmouse and stopped its shortcuts (such as ⌥Tab) from working.
- Settings → General has a “Show icon in menu bar” option. When the icon is hidden, Unmouse keeps running and its shortcuts still work; launch Unmouse again from Spotlight to open Settings.
- Unmouse now follows macOS language preferences, with English and Korean interfaces and English as the fallback. Per-app language settings take effect after relaunch.
- Menus, status messages, settings, tooltips, and accessibility text use the selected language.
- Built apps keep their translations when moved or installed on another Mac.
- The README is available in English and explains language selection.
