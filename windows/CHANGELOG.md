# Changelog: Browserdoor for Windows

What changes for users of the Windows app, released as `windows-vX.Y.Z` (see [ADR 0001](../docs/adr/0001-windows-port-in-rust-tauri.md)). The macOS app has its own [CHANGELOG.md](../CHANGELOG.md).

## 0.2.0 – 2026-12-10

- Domain rules: links to a host you list, such as your company's VPN portal, open straight in the target you chose for it, without the picker. Add them in the new Domains tab of the settings (or as `domainRules` in `config.json`). A rule covers exactly one host; if links arrive together with others that go elsewhere, or the target is gone, the picker shows as before. Without rules nothing changes.

## 0.1.2 – 2026-12-07

- Zen 1.25 opens links from other apps in its new Little Zen window, which ignores the space you pick, so links landed in the wrong space. Browserdoor now notices this, says so in the picker, and offers **Turn Off Little Zen…** under Settings → Targets: it sets Zen's "Default route for external links" to "Most recent space" (quit Zen first). You can also change it in Zen under Library → Routing.

## 0.1.1 – 2026-11-25

- Browserdoor now recognizes that it is the default browser on current Windows 11 builds: the tray icon's dot, the menu's "Make Default Browser…" and the settings no longer say otherwise.

## 0.1.0 – 2026-11-25

The first Windows version of Browserdoor: the same link picker as on macOS.

- Becomes a browser Windows can make the default; the first start offers to open the Windows settings for it and turns on autostart.
- The picker opens at the mouse for every link: Zen spaces (Zen 1.24 or later), every Chrome, Edge, Brave, Vivaldi and Chromium profile, every Firefox profile, and every other installed browser.
- Number keys or your own keys pick a target, Enter opens the default target, Ctrl+C copies the link. Links that arrive at the same time open together with one choice.
- Settings window with General, Targets and Advanced tabs: sort, rename, hide, set keys and the default target, add any program as a target, choose another Zen profile.
- Tray icon with the menu from the macOS menu bar (open a link from the clipboard, check for updates, settings); it shows a dot while Browserdoor isn't the default browser.
- Installs and updates with Scoop. Once a day Browserdoor checks for a new version and offers to update.
- English and German, following the Windows display language.
