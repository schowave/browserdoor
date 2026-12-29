# Changelog

What changed for people using Browserdoor. Each release on GitHub starts with its section from this file.

## v0.12.0 – 2026-12-30

- **Always open … in the target I pick**: check it in the picker (⌘D) and your next choice also makes a rule for that host. You find it under Settings → Rules.
- Hold ⌥ while you pick to open the link in a private window: in Chrome, Edge, Brave, Vivaldi, Chromium, Helium, Firefox, Zen, LibreWolf, Waterfox and Floorp. For other browsers the picker says that it can't.
- Links from Outlook and Teams show where they really go instead of Microsoft's Safe Links address, and rules match that host too. They still open through Microsoft's check.
- Comet and Helium are listed with their profiles. If you had added one of them yourself, set its name, key and rules again.
- Browserdoor now also notices when Zen sends links from other apps to a fixed space instead of the one you pick, not only to its Little Zen window. The button under Settings → Targets is now called **Use the Space I Pick…**.

## v0.11.1 – 2026-12-22

- Settings → Rules is easier to read: each rule reads as a sentence ("Links from 1Password to login.microsoftonline.com open in Zen · Work"), the long explanation above the list is down to one line, and **+** under the list opens the form for a new rule.

## v0.11.0 – 2026-12-20

- Rules can now be for the app a link came from: links from that app, or from that app to one host, open straight in the target you chose. For example, 1Password's sign-in with your company's Microsoft account can always open in the Zen space where you're signed in to it, while other apps' Microsoft links still show the picker. The picker shows which app a link came from ("from 1Password").
- The Domains pane is now **Rules**: each rule has an app ("Any app" for the domain rules you had), a host, or both, and every part of a rule can be changed in its row afterwards.
- `config.json` keeps all rules in one list, `rules`. Your domain rules carry over: they're read from `domainRules` and saved as `rules` the next time the settings change. For a while Browserdoor also keeps them as `domainRules`, so going back to 0.10.2 or earlier keeps your domain rules; only rules for an app are lost there.

## v0.10.2 – 2026-12-18

- When macOS doesn't let Browserdoor read a browser's profiles, **Ask Again…** has macOS ask once more: click the notice in the picker, or use the new menu bar item "Ask Again for Browser Data…" or the button under Settings → Targets. It's also the way out after updating from 0.10.0 with Homebrew, where macOS blocked Chrome, Edge or Firefox without asking, because it still held the answers given to the old, differently signed version. macOS then asks about each browser again; the link you were opening comes back in the picker.

## v0.10.1 – 2026-12-18

- Homebrew: macOS asked again after every `brew upgrade` whether Browserdoor may read your browsers' data, because each version was a new app to macOS. The Homebrew bottles are now signed with Developer ID like the download, so macOS keeps your answer across updates. You'll be asked once more after updating to this version.

## v0.10.0 – 2026-12-18

- macOS 27.3 asks before an app may read another app's data, once per browser. Browserdoor now explains first which browsers' profile lists it reads and why, then lets macOS ask, instead of the questions popping up unexplained while a link waits. A link never waits for such a question: until it's answered, or if access is refused, Browserdoor offers the profiles it read last, so your domain rules keep working. Browsers it may not read are named in the picker and under Settings → Targets, with **Allow Access…** leading to System Settings.
- On macOS 27.3, "Open Link from Clipboard…" turned `example.com/x` into `https://example.com/x`; it's `http://example.com/x` again, as on Windows.

## v0.9.0 – 2026-12-10

- Domain rules: links to a host you list, such as your company's VPN portal, open straight in the target you chose for it, without the picker. Add them in the new Domains pane of the settings (or as `domainRules` in `config.json`). A rule covers exactly one host; if links arrive together with others that go elsewhere, or the target is gone, the picker shows as before. Without rules nothing changes.

## v0.8.1 – 2026-12-07

- Zen 1.25 opens links from other apps in its new Little Zen window, which ignores the space you pick, so links landed in the wrong space. Browserdoor now notices this, says so in the picker, and offers **Turn Off Little Zen…** under Settings → Targets: it sets Zen's "Default route for external links" to "Most recent space" (quit Zen first). You can also change it in Zen under Library → Routing.

## v0.8.0 – 2026-11-14

- Browserdoor is also available as a download for Macs without Homebrew: a DMG signed with Developer ID and notarized by Apple, so it opens without a warning. It updates itself; the Homebrew install keeps updating through `brew upgrade`.

## v0.7.0 – 2026-11-13

- Browserdoor restarts itself a few seconds after `brew upgrade browserdoor`; no more quitting it and running `browserdoor` by hand. An open picker or settings window is left alone until it's closed. This starts with the upgrade *from* this version, so the step from 0.6.1 still needs it once.
- When Homebrew has no newer version yet, "Update in Terminal" says so and leaves Browserdoor running instead of restarting it.

## v0.6.1 – 2026-11-13

- v0.6.0 didn't build with the Swift of macOS 15's Xcode, so it never reached Homebrew. 0.6.1 is the same release, building on macOS 15 and later. Its changes are listed under v0.6.0 below.

## v0.6.0 – 2026-11-13

- The picker shows a link's host in bold and the rest in gray. Hosts with non-ASCII letters appear in Punycode, so a look-alike such as `аpple.com` with a Cyrillic а doesn't pass for the real one. A file shows its name and folder.
- The selected row in the picker looks like a selected menu item, and the default target carries a `↩` mark.
- Profiles of the same browser get a small lettered circle on the icon, so two Chrome profiles no longer look alike.
- Tab, ⇧Tab, Home and End move the selection in the picker; ⌘, opens the settings. A picker with every target hidden says so and offers the settings.
- A mouse resting on the picker when it opens no longer changes the preselected target; hover selects once the mouse moves.
- VoiceOver reads the picker's rows as buttons, with their key and which one is selected.
- The menu bar menu has "About Browserdoor" and "Open Link from Clipboard…"; with ⌥ it offers "Report an Issue…" and "Show Configuration in Finder". The version line and the second update item are gone.
- The menu bar icon carries a dot while Browserdoor isn't your default browser.
- The menu bar icon can be hidden in the settings or by ⌘-dragging it away; opening Browserdoor again shows the settings.
- ⌘M and ⌘H work in the settings window.
- The settings window has its tabs in the toolbar and fits each pane; only Targets can be resized, and it keeps its size.
- A target's key is set by clicking the key field and pressing the key. When the key belonged to another target, a note says so.
- Right-click a target in the settings to rename it, make it the default, hide it or remove an added app. Added apps are managed only in Targets now.
- A failure to change "Start at login" shows below the switch.
- A key you give a target in the settings now moves to that target; before, two targets could show the same key while the picker gave it to only one.
- Zen space icons that are still being extracted appear in an open picker or settings window as soon as they're ready, not only the next time.
- The picker stays on screen when more links arrive while it's open.

## v0.5.1 – 2026-11-12

- The bundle ID moved from `io.github.schowave.doorman` to `io.github.schowave.browserdoor`. The first start after updating from 0.4.x or earlier carries your settings, login item and menu bar position over. macOS ties the default browser to the bundle ID, so it asks you once to confirm Browserdoor again.
- Updating from the menu only restarts the Browserdoor that asked, not a development build running next to it.

## v0.4.0 – 2026-11-12

- Firefox profiles show up as separate targets, including the ones from Firefox's new profile manager.
- `Browserdoor.app/Contents/MacOS/Browserdoor --list-targets` prints every target and the command it opens a link with, for bug reports.

## v0.3.0 – 2026-11-10

- Doorman is now Browserdoor. See the README for the one-time `brew trust` before upgrading; settings and the `doorman` command carry over.

## v0.2.6 – 2026-11-09

- The update check uses GitHub's `releases/latest` redirect instead of the rate-limited API.

## v0.2.5 – 2026-11-09

- Homebrew installs a prebuilt bottle on macOS 15 or later, so Xcode is no longer needed there.

## v0.2.3 – 2026-11-08

- After an update, the old version's LaunchServices entry is removed, so "Open with" no longer lists it twice.

## v0.2.2 – 2026-11-08

- Links no longer get lost when Zen is running but was taken for closed.

## v0.2.0 – 2026-11-08

- Settings window: reorder, hide, rename targets, give them keys, add apps. Update check. English and German.

## v0.1.0 – 2026-11-08

- First release: a link picker for Zen workspaces, Chromium profiles and browsers.
