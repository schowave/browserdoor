# Glossary

Domain terms used in Browserdoor's code, docs and reviews. Module names in `code` live in `Sources/BrowserdoorCore` unless noted.

| Term | Meaning |
|---|---|
| **Link** | A URL Browserdoor may hand to a browser: `http`, `https` or `file`. Anything else (`javascript:`, `--flags`, …) never becomes a link. |
| **Incoming item** | What the operating system hands Browserdoor (on macOS): a URL, an `.html` file or a `.webloc` file. `LinkOpener.links(from:)` turns items into links. |
| **Target** | One entry the user can pick: a Zen space, a Chromium or Firefox profile, or a browser/app. Has a stable ID (`zen:{uuid}`, `chromium:<bundleId>:<dir>`, `firefox:<bundleId>:<path>`, `app:<bundleId>`). |
| **App ID** | The platform's stable name for an installed app: the bundle ID on macOS, on Windows the `StartMenuInternet` key for a registered browser, otherwise the path of its `.exe`. Target IDs embed it, so they are only meaningful on the computer they were made on; config is per computer, never exchanged. |
| **Zen space** | A Zen workspace, read from `zen-sessions.jsonlz4` and opened with `zen --space`. |
| **Chromium profile** | A profile of Chrome, Brave, Edge, Vivaldi, Chromium, Comet or Helium, opened with `--profile-directory`. |
| **Firefox profile** | A Firefox profile from `profiles.ini` or a profile group database, opened with `--profile <dir>`. |
| **Profile group** | Firefox's newer profile manager (since 138): profiles stored in `Profile Groups/<StoreID>.sqlite`, with one representative in `profiles.ini`. |
| **Browser data** | The files in a browser's data folder that discovery reads (`Local State`, `profiles.ini`, profile group databases, Zen's session and routing files). macOS 27.3 lets Browserdoor read them only once the user allows it per browser; a refused or pending read gives the last copy (`BrowserDataEnvironment`, `BrowserDataFolder`, `CatalogState.browsersWithoutAccess`). macOS only. |
| **Extra app** | An app the user added as a target even though it isn't a known browser. |
| **Discovery** | Finding the targets on this computer (`Discovery`, behind the `BrowserEnvironment` seam). |
| **Target catalog** | `TargetCatalog`: config + discovery → the targets, their labels, hotkeys and order; saves edits. The single source for the picker and the settings window. |
| **Default target** | The target `Enter` opens (star in the settings). |
| **Zen's default route** | Where Zen (1.25 and later) sends links from other apps: "Most recent space", a certain space, or its little window (**Little Zen**, the default). Every route but the first overrides `--space`, so the space chosen in the picker is lost (**Zen override**: `ZenRouting`, `CatalogState.zenOverride`, `TargetCatalog.removeZenOverride`). |
| **Rule** | Links from an app, to a host, or both, and the target they open in without the picker (`rules` in the config; `Config.Rule`, `Rules`, `CatalogState.directTarget`). The most specific rule that fits wins; links skip the picker only when no picker is open and all of them go to the same discovered target. A **domain rule** names only a host (exactly), an **opener rule** an app. Up to macOS 0.10.2 and Windows 0.2.0 the config had domain rules only, as `domainRules`. |
| **Always open here** | The picker's checkbox that makes a domain rule from the next choice (`PickerSession.alwaysHost`, `TargetCatalog.addRule`). |
| **Safe Link** | A link Microsoft wrapped in `safelinks.protection.outlook.com` (Outlook, Teams). The picker shows, and rules match, the link inside; the original opens (`SafeLinks`). |
| **Private window** | A browser's incognito, InPrivate or private window, opened by holding ⌥ (Alt on Windows) with a choice, in browsers with a command-line argument for it (`PrivateWindow`). |
| **Opener** | The app a link came from (`Opener`): on macOS the sender of the Apple Event that delivered it and the apps around it (`OpenerLookup`), on Windows the parent process of the launch that brought it (`system::opener_exe`), by its `.exe` path without a version folder (`rules::app_id`). Unknown when the sender is gone. |
| **Direct open** | Links that the rules send to one target, held 0.3 s so links that follow join them before they open (`DirectOpen`). A link that goes elsewhere turns the batch into a picker; quitting opens it at once. |
| **Hotkey** | The key that picks a target in the picker: custom, or an automatic number key. |
| **Picker** | The floating panel that appears for a link. |
| **Profile badge** | `ProfileBadge`: the lettered circle on the icon of a target whose app appears more than once (Chromium/Firefox profiles). |
| **Picker session** | `PickerSession`: one appearance of the picker, its links, entries and selection; turns input into effects (close, open, copy). The picker view shows it as is. |
| **Link opening** | `LinkOpener`: links + target → launch, including Zen's running/cold handling, behind the `LaunchPort` seam. |
| **Installation** | `Installation`: where Browserdoor lives, the stable link and the login item. |
| **Stable link** | The path that keeps pointing at the installed version across updates, so the login item and default-browser registration never go stale: on macOS `~/Applications/Browserdoor.app` (a symlink to Homebrew's `opt` path), on Windows Scoop's `apps\browserdoor\current\browserdoor.exe`, or `%LOCALAPPDATA%\Programs\Browserdoor\browserdoor.exe` with the installer. |
| **Login item** | What starts Browserdoor at login: on macOS the LaunchAgent that runs `open -a <stable link>`, on Windows a `Run` value in the user's registry. |
| **Resident instance** | The one Browserdoor process that stays running (menu bar or tray) and shows the picker. Later launches with links hand them to it and exit. |
| **Update policy** | `UpdatePolicy`: when to check for a new release and what to announce, behind `ReleaseSource` and `UpdatePreferences`. |
| **Put off** | "Later" on an update notice: automatic checks don't announce that release again. |
| **Zen icon cache** | `ZenIconCache`: Zen's space icons extracted from `omni.ja`, once per Zen version. |
| **Target icon** | `TargetIcons`: what a target shows (app icon, or a Zen glyph on the space color), before any image is loaded. |
| **Target ID** | `TargetID`: the stable ID of a target, formatted and parsed in one place. |
| **Browser family** | Browsers whose apps split into several targets (Zen spaces, Chromium profiles, Firefox profiles): `ZenBrowser`, `ChromiumFamily`, `FirefoxFamily`. Each owns its discovery and its target kind. |
| **Target kind** | `TargetKind`: how one target opens, owned by its browser family (`ZenSpaceKind`, `ChromiumProfileKind`, `FirefoxProfileKind`, `AppKind`): the launch commands for a running or closed app, and whether to bring the app forward afterwards. |
| **Startup** | `Startup`: everything a launch does before any UI, ending in what to show next (onboarding, reclaiming the default browser, nothing). |
| **Legacy** | What earlier versions left behind (SMAppService login item, the Doorman name, the old bundle ID), moved over by `Startup`, one step per version. |
| **Release build / dev build** | `BundleIdentity`: the Homebrew build runs as `io.github.schowave.browserdoor` and owns the user's data; dev builds run as `….dev` and stay apart. |
| **Scoop install / installer install** | Two ways to install the same Windows release build (`windows-v*` tags): with Scoop from the `schowave` bucket, which the app's update button drives, or with the Inno Setup installer, which winget uses too and whose updates the user downloads. |
| **Homebrew build / download build** | Two release builds with the same bundle ID. The Homebrew build updates through `brew upgrade`; the download build (DMG, `SPARKLE`) is signed with Developer ID, notarized and updates itself with Sparkle from the **appcast** attached to the latest release. |
