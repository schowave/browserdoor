// English and German according to the Windows display language (SPEC 2), key = English text,
// as in Resources/Localization on macOS.
const de: Record<string, string> = {
  "Copy URL": "URL kopieren",
  "Copied": "Kopiert",
  "No visible targets": "Keine sichtbaren Ziele",
  "Settings…": "Einstellungen…",
  "{n} links": "{n} Links",
  "The configuration file can't be read; defaults are in use.":
    "Die Konfigurationsdatei ist nicht lesbar; es gelten die Standardwerte.",
  "General": "Allgemein",
  "Targets": "Ziele",
  "Advanced": "Erweitert",
  "Default browser": "Standardbrowser",
  "Browserdoor is your default browser.": "Browserdoor ist dein Standardbrowser.",
  "Browserdoor is not your default browser.": "Browserdoor ist nicht dein Standardbrowser.",
  "Make Default Browser…": "Als Standardbrowser festlegen…",
  "Windows asks you to choose Browserdoor in Settings › Apps › Default apps.":
    "Windows lässt dich Browserdoor unter Einstellungen › Apps › Standard-Apps auswählen.",
  "Start at login": "Beim Anmelden starten",
  "Show in notification area": "Im Infobereich anzeigen",
  "Without the icon, start Browserdoor again to open the settings.":
    "Ohne Symbol öffnet ein erneuter Start von Browserdoor die Einstellungen.",
  "Updates": "Updates",
  "Check for updates automatically": "Automatisch nach Updates suchen",
  "Check Now": "Jetzt suchen",
  "Checking…": "Suche…",
  "Browserdoor {v} is up to date.": "Browserdoor {v} ist aktuell.",
  "Browserdoor {v} is available.": "Browserdoor {v} ist verfügbar.",
  "Update…": "Aktualisieren…",
  "Release notes": "Versionshinweise",
  "Version {v}": "Version {v}",
  "Show": "Zeigen",
  "Name": "Name",
  "Key": "Taste",
  "Default": "Standard",
  "Press a key": "Taste drücken",
  "Add App…": "App hinzufügen…",
  "Remove": "Entfernen",
  "Remove App": "App entfernen",
  "Rename": "Umbenennen",
  "Make Default Target": "Als Standardziel festlegen",
  "Remove as Default Target": "Nicht mehr Standardziel",
  "Hide in Picker": "Im Picker ausblenden",
  "Show in Picker": "Im Picker zeigen",
  "Added apps that aren't listed:": "Hinzugefügte Apps, die nicht in der Liste stehen:",
  "{key} moved here from {name}.": "{key} ist von {name} hierher gewandert.",
  "Drag to sort. Esc cancels a key, Delete removes it.":
    "Ziehen zum Sortieren. Esc bricht die Tasteneingabe ab, Entf entfernt die Taste.",
  "Zen profile": "Zen-Profil",
  "Zen's default profile": "Zens Standardprofil",
  "Choose Folder…": "Ordner wählen…",
  "Use Default": "Standard verwenden",
  "Configuration file": "Konfigurationsdatei",
  "Show in Explorer": "Im Explorer zeigen",
  "Default target": "Standardziel",
  "Hidden": "Ausgeblendet",
  "Zen sends links elsewhere, not to the space you pick. Fix in Settings…":
    "Zen leitet Links um, statt sie im gewählten Space zu öffnen. In den Einstellungen beheben…",
  "Zen sends links from other apps to its own default route, not to the space you pick.":
    "Zen schickt Links aus anderen Apps auf seine eigene Standardroute, nicht in den gewählten Space.",
  "Use the Space I Pick…": "Gewählten Space verwenden…",
  "Always open {host} in the target I pick": "{host} immer im gewählten Ziel öffnen",
  "Makes a rule (Ctrl+D); you can change or remove it in the settings under Rules.":
    "Legt eine Regel an (Strg+D); ändern oder entfernen kannst du sie in den Einstellungen unter Regeln.",
  "Alt: private window": "Alt: privates Fenster",
  "Browserdoor can't open a private window in {name}.": "In {name} kann Browserdoor kein privates Fenster öffnen.",
  "Rules": "Regeln",
  "Links that fit a rule open straight in its target, without the picker.":
    "Passende Links öffnen direkt in ihrem Ziel, ohne Picker.",
  "If several rules fit, the more specific one wins. A host must match exactly (www. counts).":
    "Passen mehrere Regeln, gewinnt die genauere. Der Host muss exakt stimmen (www. zählt mit).",
  "Add a rule": "Regel hinzufügen",
  "New Rule": "Neue Regel",
  "Links from": "Links aus",
  "to": "zu",
  "open in": "öffnen in",
  "any app": "allen Apps",
  "any host": "jedem Host",
  "Links from any app": "Links aus jeder App",
  "Links to any host": "Links zu jedem Host",
  "e.g. vpn.example.com": "z. B. vpn.example.com",
  "Cancel": "Abbrechen",
  "No rules": "Keine Regeln",
  "From": "Von",
  "Choose Program…": "Programm auswählen…",
  "App for rule {n}": "App für Regel {n}",
  "Host for rule {n}": "Host für Regel {n}",
  "Target for rule {n}": "Ziel für Regel {n}",
  "Remove rule {n}": "Regel {n} entfernen",
  "A rule needs an app, a host or both.": "Eine Regel braucht eine App, einen Host oder beides.",
  "This rule matches no link. Enter a host like vpn.example.com, or choose an app.":
    "Diese Regel passt zu keinem Link. Gib einen Host wie vpn.example.com ein oder wähle eine App.",
  "This rule matches no link: “{input}” isn't a host name. Enter one like vpn.example.com.":
    "Diese Regel passt zu keinem Link: „{input}“ ist kein Hostname. Gib einen wie vpn.example.com ein.",
  "from {apps}": "von {apps}",
  "Host": "Host",
  "Target": "Ziel",
  "Add": "Hinzufügen",
  "Not found": "Nicht gefunden",
  "“{input}” isn't a host name. Enter one like vpn.example.com, without * or an IP address.":
    "„{input}“ ist kein Hostname. Gib einen wie vpn.example.com ein, ohne * und ohne IP-Adresse.",
};

const german = (navigator.language || "en").toLowerCase().startsWith("de");

export function t(key: string, args: Record<string, string | number> = {}): string {
  let s = (german && de[key]) || key;
  for (const [k, v] of Object.entries(args)) s = s.replaceAll(`{${k}}`, String(v));
  return s;
}

export const lang = german ? "de" : "en";
