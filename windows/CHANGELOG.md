# Changelog: Browserdoor for Windows

What changes for users of the Windows app, released as `windows-vX.Y.Z` (see [ADR 0001](../docs/adr/0001-windows-port-in-rust-tauri.md)). The macOS app has its own [CHANGELOG.md](../CHANGELOG.md).

## 0.4.0 – 2026-12-30

- **Always open … in the target I pick**: check it in the picker (Ctrl+D) and your next choice also makes a rule for that host. You find it under Settings → Rules.
- Hold Alt while you pick to open the link in a private window: in Chrome, Edge, Brave, Vivaldi, Chromium, Helium, Firefox, Zen, LibreWolf, Waterfox and Floorp. For other browsers the picker says that it can't.
- Links from Outlook and Teams show where they really go instead of Microsoft's Safe Links address, and rules match that host too. They still open through Microsoft's check.
- Comet and Helium are listed with their profiles. If you used one of them before, set its name, key and rules again.
- There is now an installer for PCs without Scoop, on the release page: no admin rights needed, updates by running the new one.
- Installing Browserdoor again after uninstalling it turns on autostart and asks about the default browser again, as on the first install.
- Browserdoor now also notices when Zen sends links from other apps to a fixed space instead of the one you pick, not only to its Little Zen window. The button under Settings → Targets is now called **Use the Space I Pick…**.

## 0.3.1 – 2026-12-22

- Settings → Rules is easier to read: each rule reads as a sentence ("Links from 1Password to login.microsoftonline.com open in Zen · Work"), the long explanation above the list is down to one line, and **+ Add a rule** opens the form for a new rule.

## 0.3.0 – 2026-12-20

- Rules can now be for the program a link came from: links from that program, or from that program to one host, open straight in the target you chose. For example, 1Password's sign-in with your company's Microsoft account can always open in the Zen space where you're signed in to it, while other programs' Microsoft links still show the picker. The picker shows which program a link came from ("from 1Password").
- The Domains tab is now **Rules**: each rule has a program ("Any app" for the domain rules you had), a host, or both, and every part of a rule can be changed in its row afterwards. The program menu offers the programs links came from lately, or any `.exe` you choose. A rule for a program that updates itself into a new folder (Slack, Discord, Teams) keeps working after an update.
- `config.json` keeps all rules in one list, `rules`. Your domain rules carry over: they're read from `domainRules` and saved as `rules` the next time the settings change. For a while Browserdoor also keeps them as `domainRules`, so going back to 0.2.0 keeps your domain rules; only rules for a program are lost there.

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
