//! English and German by the Windows display language (SPEC 2); key = English text. The web
//! views have their own table (windows/ui/src/lib/i18n.ts).

use std::sync::OnceLock;

use windows_sys::Win32::Globalization::GetUserDefaultUILanguage;

fn german() -> bool {
    static GERMAN: OnceLock<bool> = OnceLock::new();
    // SAFETY: plain Win32 call. Primary language ID 0x07 is German.
    *GERMAN.get_or_init(|| (unsafe { GetUserDefaultUILanguage() } & 0x3FF) == 0x07)
}

pub fn t(key: &str) -> String {
    if !german() {
        return key.to_string();
    }
    match key {
        "About Browserdoor" => "Über Browserdoor",
        "Open Link from Clipboard…" => "Link aus der Zwischenablage öffnen…",
        "Make Default Browser…" => "Als Standardbrowser festlegen…",
        "Check for Updates…" => "Nach Updates suchen…",
        "Settings…" => "Einstellungen…",
        "Quit Browserdoor" => "Browserdoor beenden",
        "Browserdoor – not the default browser" => "Browserdoor – nicht der Standardbrowser",
        "Browserdoor Settings" => "Browserdoor-Einstellungen",
        "Make Browserdoor your default browser?" => "Browserdoor als Standardbrowser verwenden?",
        "Browserdoor shows a picker for every link you click. Choose Browserdoor as your default browser in the Windows settings that open next." => {
            "Browserdoor zeigt bei jedem Link, den du anklickst, eine Auswahl. Wähle Browserdoor in den Windows-Einstellungen, die sich gleich öffnen, als Standardbrowser."
        }
        "Open Settings" => "Einstellungen öffnen",
        "Not Now" => "Jetzt nicht",
        "Update" => "Aktualisieren",
        "Open Download Page" => "Download-Seite öffnen",
        "Later" => "Später",
        "OK" => "OK",
        "Browserdoor is up to date." => "Browserdoor ist aktuell.",
        "The update check failed." => "Die Suche nach Updates ist fehlgeschlagen.",
        "Updates" => "Updates",
        "Browserdoor {v} is available. Scoop installs it in a terminal window; Browserdoor restarts afterwards." => {
            "Browserdoor {v} ist verfügbar. Scoop installiert es in einem Terminalfenster; danach startet Browserdoor neu."
        }
        "Browserdoor {v} is available. The download page has the new installer: run it, and your settings stay." => {
            "Browserdoor {v} ist verfügbar. Auf der Download-Seite liegt der neue Installer: Führe ihn aus, deine Einstellungen bleiben."
        }
        "A link picker for Zen spaces, browser profiles and browsers." => {
            "Ein Link-Picker für Zen-Spaces, Browserprofile und Browser."
        }
        "Version {v}" => "Version {v}",
        "The clipboard holds no web link." => "In der Zwischenablage ist kein Weblink.",
        "Quit Zen First" => "Zuerst Zen beenden",
        "Zen keeps this setting while it runs and would write its own back. Quit Zen, then click “Use the Space I Pick…” again." => {
            "Zen hält diese Einstellung, solange es läuft, und würde seine eigene zurückschreiben. Beende Zen und klicke dann noch einmal auf „Gewählten Space verwenden…“."
        }
        "Use the Space You Pick in Browserdoor?" => "Den in Browserdoor gewählten Space verwenden?",
        "Zen opens links from other apps where its “Default route for external links” points: in Little Zen, a small window, or always in the same space. Either way it ignores the space you pick in Browserdoor. Browserdoor sets that route to “Most recent space”; your routes in Zen stay as they are. You can change it back in Zen under Library → Routing." => {
            "Zen öffnet Links aus anderen Apps dort, wohin „Default route for external links“ zeigt: in Little Zen, einem kleinen Fenster, oder immer im selben Space. Beides ignoriert den in Browserdoor gewählten Space. Browserdoor stellt diese Route auf „Most recent space“; deine Routen in Zen bleiben, wie sie sind. Zurückstellen kannst du das in Zen unter Library → Routing."
        }
        "Change Setting" => "Einstellung ändern",
        "Cancel" => "Abbrechen",
        "Couldn't change Zen's setting: {e}" => "Zens Einstellung konnte nicht geändert werden: {e}",
        "Couldn't save the rule for {v}." => "Die Regel für {v} konnte nicht gespeichert werden.",
        "{v} (opens through Microsoft Safe Links)" => "{v} (öffnet über Microsoft Safe Links)",
        other => return other.to_string(),
    }
    .to_string()
}

pub fn tv(key: &str, version: &str) -> String {
    t(key).replace("{v}", version)
}
