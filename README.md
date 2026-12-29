<div align="center">

<img src="Resources/Icon/AppIcon.svg" width="112" alt="Browserdoor app icon: a door standing ajar with warm light">

# Browserdoor

A link picker for macOS and Windows. Click a link anywhere, then choose the Zen space, Chrome or Firefox profile, or browser it opens in.

[schowave.github.io/browserdoor](https://schowave.github.io/browserdoor/)

[![CI](https://github.com/schowave/browserdoor/actions/workflows/ci.yml/badge.svg)](https://github.com/schowave/browserdoor/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/schowave/browserdoor?sort=semver)](https://github.com/schowave/browserdoor/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/16647/badge)](https://www.bestpractices.dev/projects/16647)

<img src="docs/demo.gif" width="720" alt="Animated demo: a link is clicked in a chat app, the Browserdoor picker appears at the pointer listing Zen spaces, Chrome profiles and Safari; the down arrow selects the Client space, Return opens it, and Zen shows the new tab in the Client space">

</div>

## Why I built it

I use [Zen](https://zen-browser.app) with one space per client, each with its own container. Links from Slack, Mail or Teams always opened in whatever space happened to be active, so I kept ending up in the wrong account and moving tabs around by hand.

[Browserosaurus](https://github.com/will-stone/browserosaurus) and [Finicky](https://github.com/johnste/finicky) solve this for browsers, but not for spaces inside a browser. Browserdoor shows each Zen space as its own entry, next to Chrome and Firefox profiles and your other browsers. You pick one with a number key or a click.

What it does:

- reads your Zen spaces (names, icons, colors) and opens links with Zen's `--space` flag (Zen 1.24 or later)
- lists every profile of Chrome, Brave, Edge, Vivaldi, Chromium, Comet and Helium separately
- lists every Firefox profile separately, including the ones from Firefox's new profile manager
- only shows real browsers, so terminals, web-app wrappers and test builds stay out of the list
- shows where a link from Outlook or Teams really goes, instead of Microsoft's Safe Links address, and still opens it through Microsoft's check
- collects links that arrive at the same moment into one picker, so one choice opens them all
- runs as a small menu bar app on macOS (Swift/SwiftUI) and a tray app on Windows (Rust/Tauri). The only network request is the update check, which you can turn off.

## Requirements

- macOS 14 (Sonoma) or later, or Windows 11 (x64 or Arm)
- No Xcode on macOS 15 or later (Apple Silicon and Intel): Homebrew installs a prebuilt bottle. On macOS 14 it builds from source and needs Xcode 16.
- For spaces: [Zen](https://zen-browser.app) 1.24 or later. Older versions show up as a single entry.

## Installation

```sh
brew install schowave/tap/browserdoor
browserdoor
```

`browserdoor` starts the app and always points at the installed version.

**Without Homebrew:** [download Browserdoor.dmg](https://github.com/schowave/browserdoor/releases/latest/download/Browserdoor.dmg) (older versions are on the [releases page](https://github.com/schowave/browserdoor/releases)), open it and drag Browserdoor to Applications. The DMG is signed and notarized by Apple, so it opens without a warning. This build updates itself: it checks once a day (switch it off under *Settings*), shows what's new and installs the update when you agree.

On first launch Browserdoor asks whether it should become your default browser (macOS asks you to confirm) and adds a login item. A Homebrew install also gets a link at `~/Applications/Browserdoor.app`. That link keeps working after `brew upgrade`, and Browserdoor restarts itself once an upgrade is in. Upgrading from 0.6.1 or earlier, quit Browserdoor from the menu bar once and run `browserdoor` again.

### Windows

```powershell
scoop bucket add schowave https://github.com/schowave/scoop-bucket
scoop install schowave/browserdoor
browserdoor
```

**Without Scoop:** version 0.4.0 and later come with an installer on the [releases page](https://github.com/schowave/browserdoor/releases) (`browserdoor-…-windows-x64-setup.exe`, or `arm64` for Windows on Arm). It needs no admin rights. It isn't signed, so Windows SmartScreen may warn: choose *More info → Run anyway*. Use either Scoop or the installer, not both.

The first start registers Browserdoor as a browser, turns on autostart and offers to open the Windows settings, where you choose Browserdoor as the default web browser (Windows lets only you make that choice). Browserdoor then lives in the notification area; its menu has the settings, and a dot on the icon means it isn't the default browser. The Windows app has its own [changelog](windows/CHANGELOG.md) and version numbers.

<details>
<summary><b>Upgrading from Doorman (0.2.x) or Browserdoor 0.4.x</b></summary>

Browserdoor was called Doorman up to version 0.2.6. Homebrew only loads formulae you trust, and that trust is tied to the formula name, so trust the new name once before upgrading:

```sh
brew trust --formula schowave/tap/browserdoor
brew upgrade doorman && browserdoor
```

`brew upgrade` moves the `doorman` install over by itself. Your settings and `~/.config/doorman` (now `~/.config/browserdoor`) carry over, and the old command `doorman` keeps working.

Version 0.5.0 moved the app's bundle ID from `io.github.schowave.doorman` to `io.github.schowave.browserdoor`. The first start after updating from 0.4.x or earlier carries your settings, login item and menu bar position over. macOS ties the default browser to the bundle ID, so it asks you once to confirm Browserdoor again.
</details>

## Usage

Click a link in any app and the picker opens at the mouse pointer:

| Key | Action |
|---|---|
| `1` … `9`, `0`, or a custom key | Open the link in that target |
| `↑` `↓`, then `Enter` | Move the selection, then open |
| `⌥` with any of these, or with a click | Open in a private window |
| `⌘D` | Always open links to this host in the target you pick next |
| `⌘C` | Copy the URL(s) |
| `Esc`, or a click outside the panel | Cancel |

On Windows, use `Ctrl` instead of `⌘` and `Alt` instead of `⌥`. Private windows work in Chrome, Edge, Brave, Vivaldi, Chromium, Helium, Firefox, Zen, LibreWolf, Waterfox and Floorp; for other browsers the picker says that it can't open one. A private window in Zen belongs to no space.

Links that always belong in one place can skip the picker: a rule opens them straight in their target. A rule is for links to a host, links from an app (such as 1Password's sign-in with your company account), or both (see [Configuration](#configuration)). The quickest way to make one is in the picker: check **Always open … in the target I pick**, then pick.

The menu bar icon has **Settings…** (⌘,) and **Check for Updates…**. If Browserdoor isn't your default browser, the menu tells you and offers to fix it. The app is in English or German, depending on your system language.

## Configuration

Open **Settings…** from the menu bar, or run `browserdoor` while it's already running. Under *Targets* you can drag entries into a different order, hide them, rename them, give them a key and star the one `Enter` should open. **+** adds any app, **−** removes it again. *Rules* lists the rules whose links skip the picker: the app each is for, its host and the target its links open in; each reads as a sentence, "Links from 1Password to login.microsoftonline.com open in Zen · Work". **+** opens the form for a new rule: pick an app or "any app", type a host (or paste a link; optional once you picked an app), pick the target and click **Add**. Every part of a rule can be changed in its row afterwards. The picker shows which app a link came from ("from 1Password"). *General* has the default browser, login item and update check, *Advanced* the Zen profile and the config file.

Everything ends up in `~/.config/browserdoor/config.json`, so you can also edit that by hand or keep it in your dotfiles:

```json
{
  "defaultTarget": "zen:{b4ac0402-9e47-4873-89b6-5dfeffe77a7e}",
  "order": ["zen:{b4ac0402-9e47-4873-89b6-5dfeffe77a7e}", "app:com.apple.Safari"],
  "hidden": ["app:com.google.Chrome.beta"],
  "extraApps": ["com.googlecode.iterm2"],
  "targets": {
    "zen:{b4ac0402-9e47-4873-89b6-5dfeffe77a7e}": { "label": "Personal", "hotkey": "p" }
  },
  "zen": { "profilePath": null },
  "rules": [
    { "host": "vpn.example.com", "target": "zen:{b4ac0402-9e47-4873-89b6-5dfeffe77a7e}" },
    { "app": "com.1password.1password", "host": "login.microsoftonline.com", "target": "zen:{b4ac0402-9e47-4873-89b6-5dfeffe77a7e}" }
  ]
}
```

| Key | Meaning |
|---|---|
| `defaultTarget` | Target that `Enter` opens. Without it, the first entry. |
| `order` | Targets listed first, in this order. All other targets follow in the default order: Zen workspaces, then Chromium profiles, then Firefox profiles, then other browsers A–Z. |
| `hidden` | Targets left out of the picker. |
| `extraApps` | Bundle IDs of apps that aren't known browsers but should appear anyway. |
| `targets.<id>.label` | Display name for the target. |
| `targets.<id>.hotkey` | A single key that opens this target. Targets without one get number keys. If two targets have the same key, the first one in the list keeps it. |
| `zen.profilePath` | Zen profile to use when it isn't the default profile from `profiles.ini`. |
| `rules` | Links that fit a rule open in its `target` without the picker. A rule names an `app` (the bundle ID of the app the link came from), a `host` (exactly that host; `www.example.com` needs a rule of its own), or both; the most specific one wins, then the first in the list. If a link that arrives with them fits no rule or another target, or the target is gone, the picker shows as usual. |
| `domainRules` | Written by Browserdoor next to `rules`: the rules without an app, host → target ID, for 0.10.2 and older, which only know this key. Read only when `rules` is missing. |

Target IDs come in four forms:

| ID | Target |
|---|---|
| `zen:{uuid}` | A Zen workspace |
| `chromium:<bundleId>:<profileDir>` | A Chromium profile, e.g. `chromium:com.google.Chrome:Profile 2` |
| `firefox:<bundleId>:<profilePath>` | A Firefox profile, e.g. `firefox:org.mozilla.firefox:Profiles/x1y2.default-release` |
| `app:<bundleId>` | Any other browser |

Browserdoor reads the file each time the picker opens, so changes apply right away. If the file is broken, the picker shows a warning and falls back to the defaults.

## How it works

Zen keeps its spaces in `zen-sessions.jsonlz4` in the profile folder (Mozilla's LZ4 format). Browserdoor reads that file and opens a link with `zen --space "{uuid}" <url>`. If Zen is already running, the command goes to that instance; if not, Browserdoor starts Zen through LaunchServices and it opens in the chosen space. The space icons come from Zen's `omni.ja` and are cached per Zen version.

Chromium profiles come from each browser's `Local State` file, and links open with `open -na <App> --args --profile-directory=<dir> <url>`.

Firefox profiles come from `profiles.ini`, and the ones made with Firefox's profile manager from its database in `Profile Groups/`. Links open with `open -na Firefox --args --profile <dir> <url>`: if that profile is already open, the link goes to its window, otherwise Firefox starts with it. With only one profile, Firefox stays a single entry. Firefox Developer Edition and Nightly share Firefox's profiles and show up as single entries.

The details are in [SPEC.md](SPEC.md).

## Troubleshooting

<details>
<summary><b>A Zen workspace I just created is missing</b></summary>

Zen doesn't write its session file after every change. The space shows up once Zen has saved, which usually doesn't take long.
</details>

<details>
<summary><b>Zen shows up as one entry without workspaces</b></summary>

You need Zen 1.24 or later, since that's where `--space` came in. If you don't use Zen's default profile, pick yours under *Settings → Advanced*.
</details>

<details>
<summary><b>Zen opens links in a small window or in another space than the one I picked</b></summary>

From Zen 1.25, Zen sends links from other apps to its own "Default route for external links": a small window (*Little Zen*) unless you changed it. Any route but "Most recent space" ignores the space Browserdoor asks for. Browserdoor notices this, says so in the picker and offers **Use the Space I Pick…** under *Settings → Targets*, which sets the route to "Most recent space"; quit Zen before you click it. You can also set it yourself in Zen under Library → Routing.

Routes you made in Zen for certain sites always win over Browserdoor's choice. If only some links land in the wrong space, look for a route that matches them there.
</details>

<details>
<summary><b>Firefox shows profiles I never use</b></summary>

Firefox creates a profile for every installation it has seen, and old ones stay in `profiles.ini`. Hide them under *Settings → Targets*, or delete them in `about:profiles`. Browserdoor already leaves out the empty `default` profile Firefox creates next to `default-release`.
</details>

<details>
<summary><b>A browser is missing from the list</b></summary>

Browserdoor only lists known browsers from `/Applications`, `~/Applications` and `/System`. Add anything else with **+** under *Settings → Targets*.
</details>

<details>
<summary><b>"Start at login" is on, but Browserdoor doesn't start at login</b></summary>

The checkmark only means the LaunchAgent exists. macOS can still block it, so check **System Settings → General → Login Items & Extensions** and allow Browserdoor under *Allow in the Background*.
</details>

<details>
<summary><b>Links still open in my old browser</b></summary>

Open the menu bar menu. If it says Browserdoor isn't your default browser, choose **Make Default Browser** and confirm the macOS dialog.
</details>

Something else? [Open an issue](https://github.com/schowave/browserdoor/issues/new/choose). The bug report form asks for the output of this command, which lists every target Browserdoor found and the command it opens a link with:

```sh
"$(brew --prefix)/opt/browserdoor/Browserdoor.app/Contents/MacOS/Browserdoor" --list-targets
```

## Updates

Browserdoor looks for a new release on GitHub once a day (you can switch that off in the settings). What changed is in [CHANGELOG.md](CHANGELOG.md). If there is one, **Update in Terminal** runs `brew upgrade browserdoor`. Or do it yourself:

```sh
brew upgrade browserdoor
```

A running Browserdoor notices the new version a few seconds later and restarts itself.

**Windows:** Browserdoor checks the Scoop bucket once a day. **Update** quits it, runs `scoop update browserdoor` in a terminal window and starts it again. To update by hand, quit Browserdoor from its tray menu first, then run `scoop update browserdoor`. If you used the installer, Browserdoor opens the download page instead; run the new installer, your settings stay.

## Uninstall

Quit Browserdoor from the menu bar, then remove the app: `brew uninstall browserdoor`, or for the download, move `/Applications/Browserdoor.app` to the Trash. Then remove what it left behind:

```sh
rm -f ~/Applications/Browserdoor.app ~/Library/LaunchAgents/io.github.schowave.browserdoor.plist
rm -rf ~/.config/browserdoor ~/Library/Caches/io.github.schowave.browserdoor
defaults delete io.github.schowave.browserdoor
```

Then pick another default browser in **System Settings → Desktop & Dock → Default web browser**.

**Windows:** `scoop uninstall browserdoor`, or for the installer **Settings → Apps → Installed apps**, quits Browserdoor and removes its registration and autostart. Your settings stay in `%APPDATA%\Browserdoor`; delete that folder too if you like. Then pick another default browser in **Settings → Apps → Default apps**.

## Development

Tooling and tasks run through [mise](https://mise.jdx.dev); Swift comes from Xcode. [CONTRIBUTING.md](CONTRIBUTING.md) has the checklist for pull requests, and [SECURITY.md](SECURITY.md) how to report a vulnerability. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

```sh
mise run setup      # actionlint, shellcheck, swiftformat (pinned in mise.toml), Swift packages
mise tasks          # list all tasks
mise run test       # unit tests
mise run run        # build build/Browserdoor.app and start it
mise run fmt        # swiftformat (alias of format)
mise run targets    # print the targets found on this Mac and the command each opens a link with
mise run check      # everything CI runs (the ci task): lint, unit tests, docs check, release-script tests, app bundle, formula check
mise run demo-gif   # re-render docs/demo.gif from docs/demo/frames.py
mise run social-preview  # re-render docs/social/preview.png (GitHub social preview)
mise run site       # assemble the homepage (site/) in build/site; pages.yml publishes it
mise run check-dmg  # the download build (Sparkle) as an ad-hoc signed DMG in build/
mise run check-release v1.2.3  # a published DMG as users get it: notarized, signed for Sparkle
mise run stats     # downloads per release (about the number of installs; brew, dmg, Windows zip), visitors, referrers
```

The logic lives in `Sources/BrowserdoorCore` and is tested without the UI; `Sources/Browserdoor` is the app itself. [GLOSSARY.md](GLOSSARY.md) explains the terms used in the code. The tasks in `.mise/tasks/` are plain shell scripts, and the Homebrew formula calls `.mise/tasks/install` directly, so installing doesn't need mise.

### Releases and dependencies

`mise run release vX.Y.Z` checks that `main` is pushed and clean, runs `mise run check`, pushes the tag and puts the version's section from [CHANGELOG.md](CHANGELOG.md) on top of the release notes. The tag runs [`release.yml`](.github/workflows/release.yml): tests, build, GitHub release, bottles for Apple Silicon and Intel (built on macOS 15) attached to the release, and an updated `Formula/browserdoor.rb` with a `bottle do` block in [schowave/homebrew-tap](https://github.com/schowave/homebrew-tap). CI also builds the formula from a source tarball as a bottle (`mise run bottle`), pours that bottle again and runs `brew test` and `brew audit --strict`.

Next to the bottles, the release builds the download build: a DMG signed with Developer ID, notarized, and updating itself with [Sparkle](https://sparkle-project.org) from the `appcast.xml` attached to the release. Until its secrets exist it skips itself; [`release.yml`](.github/workflows/release.yml) lists them, and setting them up takes one Apple Developer account:

1. **Developer ID certificate:** in Xcode, *Settings → Accounts → Manage Certificates → + → Developer ID Application*, then export it from Keychain Access as `.p12` with a password. Secrets `DEVELOPER_ID_CERT_P12` (`base64 -i cert.p12`) and `DEVELOPER_ID_CERT_PASSWORD`.
2. **Notarization:** an App Store Connect API key (*Users and Access → Integrations → Team Keys*, role Developer). Secrets `NOTARY_API_KEY` (the `.p8` file's text), `NOTARY_API_KEY_ID` and `NOTARY_API_ISSUER`.
3. **Sparkle keys:** after `mise run check-dmg`, `.build/sparkle/artifacts/sparkle/Sparkle/bin/generate_keys` puts a key pair into your login keychain and prints the public key: repository variable `SPARKLE_PUBLIC_KEY`. `generate_keys -x sparkle.key` exports the private key: secret `SPARKLE_PRIVATE_KEY`, then delete the file. Keep the keychain item: losing the private key means the installed apps can't update any more.

Renovate opens a weekly pull request with all minor and patch updates, one for the mise tools and one per major update of a GitHub Action, and waits seven days after a release before picking it up. GitHub merges each of them once CI is green. Other major updates (npm, Cargo, mise tools) wait on the Dependency Dashboard issue until ticked there, and are merged by hand, since one can need a change to the toolchain; `typescript` stays at 6 (the type check runs on TypeScript 7 through `@typescript/native`). If a merge changes the app itself, [`auto-release.yml`](.github/workflows/auto-release.yml) tags and releases the next patch version.

## Acknowledgements

Thanks to [Browserosaurus](https://github.com/will-stone/browserosaurus) and [Finicky](https://github.com/johnste/finicky) for the idea, and to the [Zen](https://github.com/zen-browser/desktop) team for the `--space` flag that makes this possible.

## License

[MIT](LICENSE) © David Schowalter
