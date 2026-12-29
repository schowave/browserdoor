//! Picker session: one appearance of the picker, its links, entries and selection; turns input
//! into effects. The window only renders it and performs the effects.

use std::collections::HashMap;

use crate::badge::ProfileBadge;
use crate::catalog::{CatalogState, PickerEntry};
use crate::config::Rule;
use crate::rules::{self, Opener};
use crate::target::Target;

/// A key press as the web view reports it (`KeyboardEvent.key` and modifiers).
#[derive(Debug, Clone, PartialEq, Eq, serde::Deserialize)]
pub struct KeyPress {
    pub key: String,
    #[serde(default)]
    pub ctrl: bool,
    #[serde(default)]
    pub alt: bool,
    #[serde(default)]
    pub shift: bool,
    #[serde(default)]
    pub meta: bool,
}

/// What the user does in the picker.
#[derive(Debug, Clone, PartialEq, serde::Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum PickerInput {
    Key(KeyPress),
    Click {
        row: usize,
        /// With Alt: in a private window.
        #[serde(default)]
        alt: bool,
    },
    /// The mouse is over a row, at (x, y) in the window.
    Hover {
        row: usize,
        x: f64,
        y: f64,
    },
    CopyButton,
    /// The "Always open … here" checkbox.
    AlwaysButton,
    /// The settings button of an empty picker.
    SettingsButton,
    /// The window lost keyboard focus (click outside).
    LostFocus,
}

/// What the picker's host has to do, in order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PickerEffect {
    Close,
    Open(Vec<String>, Target),
    /// Open in a private window.
    OpenPrivately(Vec<String>, Target),
    /// Add the rule that sends links to `host` to this target from now on.
    AddRule {
        host: String,
        target: Target,
    },
    Copy(String),
    /// Show the settings window on its Targets tab.
    OpenSettings,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum KeyAction {
    Cancel,
    Confirm,
    ConfirmPrivately,
    MoveUp,
    MoveDown,
    MoveFirst,
    MoveLast,
    Copy,
    Settings,
    ToggleAlways,
    Pick(usize),
    PickPrivately(usize),
    Ignore,
}

/// How far (px) the mouse has to move before hover selects.
pub const MOVE_THRESHOLD: f64 = 2.0;

#[derive(Debug, Clone, PartialEq)]
pub struct PickerSession {
    pub links: Vec<String>,
    pub entries: Vec<PickerEntry>,
    pub selection: usize,
    /// The links were copied during this session.
    pub copied: bool,
    /// The host "Always open … here" makes a rule for: the one all links go to. None hides it: links
    /// to several hosts or to none, an opener rule that would win, or an unreadable config, which
    /// saving would replace.
    pub always_host: Option<String>,
    /// "Always open … here" is ticked: the next choice also becomes a rule.
    pub always: bool,
    /// The target last picked for a private window whose browser has none Browserdoor can open.
    pub without_private_window: Option<String>,
    /// The rules when the picker opened.
    rules: Vec<Rule>,
    pub config_is_unreadable: bool,
    /// Zen's default route for links from other apps overrides the space (SPEC 3.1); the picker
    /// says so and points to the settings.
    pub zen_override: bool,
    /// The row `Enter` opens until the selection moves; it carries the ↩ mark.
    pub default_row: Option<usize>,
    pub badges: HashMap<String, ProfileBadge>,
    /// Where the mouse was first seen. Hover only selects once it has moved away from there, so
    /// a pointer that happens to rest on a row doesn't override the default.
    first_pointer: Option<(f64, f64)>,
    pointer_moved: bool,
}

impl PickerSession {
    pub fn new(
        links: Vec<String>,
        entries: Vec<PickerEntry>,
        default_index: Option<usize>,
        config_is_unreadable: bool,
    ) -> Self {
        let default_row = default_index.filter(|i| *i < entries.len());
        let badges = ProfileBadge::badges(&entries.iter().map(|e| (&e.target, e.label.as_str())).collect::<Vec<_>>());
        PickerSession {
            links,
            selection: default_row.unwrap_or(0),
            entries,
            copied: false,
            always_host: None,
            always: false,
            without_private_window: None,
            rules: vec![],
            config_is_unreadable,
            zen_override: false,
            default_row,
            badges,
            first_pointer: None,
            pointer_moved: false,
        }
    }

    /// `openers[i]` is the app `links[i]` came from, if known.
    pub fn from_catalog(links: Vec<String>, openers: &[Option<Opener>], catalog: &CatalogState) -> Self {
        let entries = catalog.picker_entries();
        let default = catalog.default_index(&entries);
        let mut session = PickerSession::new(links, entries, default, catalog.config_is_unreadable);
        session.zen_override = catalog.zen_override.is_some();
        session.rules = catalog.rules.clone();
        if !catalog.config_is_unreadable {
            session.always_host = common_host(&session.links, openers, &session.rules);
        }
        session
    }

    /// More links arrived from `opener` while the picker is open; one choice opens them all.
    pub fn add(&mut self, more: Vec<String>, opener: Option<&Opener>) {
        let openers = vec![opener.cloned(); more.len()];
        if !more.is_empty() && self.always_host != common_host(&more, &openers, &self.rules) {
            self.always_host = None;
            self.always = false;
        }
        for l in more {
            if !self.links.contains(&l) {
                self.links.push(l);
            }
        }
    }

    /// Effects to perform; None if the input isn't the picker's.
    pub fn handle(&mut self, input: PickerInput) -> Option<Vec<PickerEffect>> {
        match input {
            PickerInput::Key(press) => {
                let hotkeys: Vec<Option<char>> = self.entries.iter().map(|e| e.hotkey).collect();
                match key_action(&press, &hotkeys) {
                    KeyAction::Ignore => return None,
                    KeyAction::Cancel => return Some(vec![PickerEffect::Close]),
                    KeyAction::Confirm => return Some(self.pick(self.selection)),
                    KeyAction::ConfirmPrivately => return Some(self.pick_privately(self.selection)),
                    KeyAction::MoveUp => self.move_selection(-1),
                    KeyAction::MoveDown => self.move_selection(1),
                    KeyAction::MoveFirst => self.select(0),
                    KeyAction::MoveLast => self.select(self.entries.len().saturating_sub(1)),
                    KeyAction::Copy => return Some(self.copy()),
                    KeyAction::Settings => return Some(vec![PickerEffect::Close, PickerEffect::OpenSettings]),
                    KeyAction::ToggleAlways => self.toggle_always(),
                    KeyAction::Pick(row) => return Some(self.pick(row)),
                    KeyAction::PickPrivately(row) => return Some(self.pick_privately(row)),
                }
                Some(vec![])
            }
            PickerInput::Click { row, alt: false } => Some(self.pick(row)),
            PickerInput::Click { row, alt: true } => Some(self.pick_privately(row)),
            PickerInput::Hover { row, x, y } => {
                if !self.pointer_moved {
                    match self.first_pointer {
                        None => {
                            self.first_pointer = Some((x, y));
                            return Some(vec![]);
                        }
                        Some((fx, fy)) if (x - fx).hypot(y - fy) < MOVE_THRESHOLD => return Some(vec![]),
                        Some(_) => self.pointer_moved = true,
                    }
                }
                self.select(row);
                Some(vec![])
            }
            PickerInput::CopyButton => Some(self.copy()),
            PickerInput::AlwaysButton => {
                self.toggle_always();
                Some(vec![])
            }
            PickerInput::SettingsButton => Some(vec![PickerEffect::Close, PickerEffect::OpenSettings]),
            PickerInput::LostFocus => Some(vec![PickerEffect::Close]),
        }
    }

    fn select(&mut self, row: usize) {
        if row < self.entries.len() {
            if row != self.selection {
                // The notice was about the choice before.
                self.without_private_window = None;
            }
            self.selection = row;
        }
    }

    fn move_selection(&mut self, delta: isize) {
        let n = self.entries.len() as isize;
        if n > 0 {
            self.select(((self.selection as isize + delta).rem_euclid(n)) as usize);
        }
    }

    fn pick(&self, row: usize) -> Vec<PickerEffect> {
        let Some(entry) = self.entries.get(row) else { return vec![] };
        let mut effects = vec![PickerEffect::Close, PickerEffect::Open(self.links.clone(), entry.target.clone())];
        if let Some(host) = self.always_host.clone().filter(|_| self.always) {
            effects.push(PickerEffect::AddRule { host, target: entry.target.clone() });
        }
        effects
    }

    /// A private choice makes no rule: a rule opens a normal window. If the browser has no private
    /// window Browserdoor can open, the picker stays and says so.
    fn pick_privately(&mut self, row: usize) -> Vec<PickerEffect> {
        let Some(entry) = self.entries.get(row) else { return vec![] };
        if !entry.target.opens_privately() {
            self.without_private_window = Some(entry.label.clone());
            return vec![];
        }
        vec![PickerEffect::Close, PickerEffect::OpenPrivately(self.links.clone(), entry.target.clone())]
    }

    fn toggle_always(&mut self) {
        self.always = self.always_host.is_some() && !self.always;
    }

    fn copy(&mut self) -> Vec<PickerEffect> {
        self.copied = true;
        vec![PickerEffect::Copy(self.links.join("\n"))]
    }
}

/// The one host a new rule can name for every link; None if there is none.
fn common_host(links: &[String], openers: &[Option<Opener>], rules: &[Rule]) -> Option<String> {
    let mut hosts = links
        .iter()
        .enumerate()
        .map(|(i, link)| rules::host_for_new_rule(rules, link, openers.get(i).and_then(Option::as_ref)));
    let first = hosts.next()??;
    hosts.all(|host| host.as_ref() == Some(&first)).then_some(first)
}

/// Maps a key press to what it should do (SPEC 4, Windows: Ctrl instead of ⌘). Alt with a key that
/// opens a target opens it in a private window (SPEC 4.4).
fn key_action(press: &KeyPress, hotkeys: &[Option<char>]) -> KeyAction {
    match press.key.as_str() {
        "Escape" => return KeyAction::Cancel,
        "Enter" if press.alt && !press.ctrl => return KeyAction::ConfirmPrivately,
        "Enter" => return KeyAction::Confirm,
        "ArrowUp" => return KeyAction::MoveUp,
        "ArrowDown" => return KeyAction::MoveDown,
        "Home" => return KeyAction::MoveFirst,
        "End" => return KeyAction::MoveLast,
        "Tab" => {
            return match (press.ctrl || press.alt || press.meta, press.shift) {
                (false, false) => KeyAction::MoveDown,
                (false, true) => KeyAction::MoveUp,
                _ => KeyAction::Ignore,
            };
        }
        _ => {}
    }
    let mut chars = press.key.chars();
    let (Some(c), None) = (chars.next(), chars.next()) else { return KeyAction::Ignore };
    let key = c.to_lowercase().next().unwrap_or(c);
    let ctrl_only = press.ctrl && !press.alt && !press.meta && !press.shift;
    if ctrl_only && key == 'c' {
        return KeyAction::Copy;
    }
    if ctrl_only && key == ',' {
        return KeyAction::Settings;
    }
    if ctrl_only && key == 'd' {
        return KeyAction::ToggleAlways;
    }
    // Ctrl+Alt is AltGr on many layouts (`@` on German keyboards): a typed character, not a shortcut.
    let alt_gr = press.ctrl && press.alt;
    if (press.ctrl || press.meta) && !alt_gr {
        return KeyAction::Ignore;
    }
    match hotkeys.iter().position(|h| *h == Some(key)) {
        Some(i) if press.alt && !alt_gr => KeyAction::PickPrivately(i),
        Some(i) => KeyAction::Pick(i),
        None => KeyAction::Ignore,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::target::TargetKind;

    fn entry(id: &str, key: char) -> PickerEntry {
        PickerEntry {
            target: Target { id: id.into(), name: id.into(), kind: TargetKind::App { exe: format!("{id}.exe") } },
            label: id.into(),
            hotkey: Some(key),
        }
    }

    fn key(k: &str) -> PickerInput {
        PickerInput::Key(KeyPress { key: k.into(), ctrl: false, alt: false, shift: false, meta: false })
    }

    fn session() -> PickerSession {
        PickerSession::new(
            vec!["https://a.com/".into()],
            vec![entry("a", '1'), entry("b", '2'), entry("c", 'w')],
            Some(1),
            false,
        )
    }

    #[test]
    fn default_row_is_preselected_and_enter_opens_it() {
        let mut s = session();
        assert_eq!(s.selection, 1);
        let fx = s.handle(key("Enter")).unwrap();
        assert!(matches!(&fx[1], PickerEffect::Open(_, t) if t.id == "b"));
    }

    #[test]
    fn navigation_wraps_and_hotkeys_pick() {
        let mut s = session();
        s.handle(key("ArrowDown"));
        s.handle(key("ArrowDown"));
        assert_eq!(s.selection, 0);
        s.handle(key("ArrowUp"));
        assert_eq!(s.selection, 2);
        s.handle(key("Home"));
        assert_eq!(s.selection, 0);
        s.handle(PickerInput::Key(KeyPress { key: "Tab".into(), shift: true, ctrl: false, alt: false, meta: false }));
        assert_eq!(s.selection, 2);
        let fx = s.handle(key("W")).unwrap();
        assert!(matches!(&fx[1], PickerEffect::Open(_, t) if t.id == "c"));
        assert_eq!(s.handle(key("x")), None);
        assert_eq!(s.handle(key("Escape")), Some(vec![PickerEffect::Close]));
    }

    #[test]
    fn ctrl_shortcuts_and_alt_gr() {
        let mut s = session();
        let ctrl =
            |k: &str| PickerInput::Key(KeyPress { key: k.into(), ctrl: true, alt: false, shift: false, meta: false });
        assert_eq!(s.handle(ctrl("c")), Some(vec![PickerEffect::Copy("https://a.com/".into())]));
        assert!(s.copied);
        assert_eq!(s.handle(ctrl(",")), Some(vec![PickerEffect::Close, PickerEffect::OpenSettings]));
        assert_eq!(s.handle(ctrl("1")), None);
        let ctrl_shift_c =
            PickerInput::Key(KeyPress { key: "C".into(), ctrl: true, alt: false, shift: true, meta: false });
        assert_eq!(s.handle(ctrl_shift_c), None, "exactly Ctrl, as macOS wants exactly ⌘");
        let alt_gr = PickerInput::Key(KeyPress { key: "w".into(), ctrl: true, alt: true, shift: false, meta: false });
        assert!(matches!(&s.handle(alt_gr).unwrap()[1], PickerEffect::Open(_, t) if t.id == "c"));
    }

    #[test]
    fn hover_needs_the_mouse_to_move_first() {
        let mut s = session();
        s.handle(PickerInput::Hover { row: 0, x: 10.0, y: 10.0 });
        assert_eq!(s.selection, 1);
        s.handle(PickerInput::Hover { row: 0, x: 11.0, y: 10.5 });
        assert_eq!(s.selection, 1);
        s.handle(PickerInput::Hover { row: 0, x: 13.0, y: 10.0 });
        assert_eq!(s.selection, 0);
        s.handle(PickerInput::Hover { row: 2, x: 13.0, y: 10.0 });
        assert_eq!(s.selection, 2);
    }

    #[test]
    fn links_collect() {
        let mut s = session();
        s.add(vec!["https://a.com/".into(), "https://b.com/".into()], None);
        assert_eq!(s.links, ["https://a.com/", "https://b.com/"]);
    }

    fn browsers(rules: Vec<Rule>, unreadable: bool) -> CatalogState {
        let target =
            |id: &str, exe: &str| Target { id: id.into(), name: id.into(), kind: TargetKind::App { exe: exe.into() } };
        let targets = vec![target("chrome", "chrome.exe"), target("opera", "opera.exe")];
        CatalogState::new(crate::Config { rules: Some(rules), ..Default::default() }, targets, unreadable)
    }

    fn open(links: &[&str], catalog: &CatalogState, opener: Option<&str>) -> PickerSession {
        let opener = opener.map(|exe| Opener { app_ids: vec![exe.into()], name: exe.into() });
        let links: Vec<String> = links.iter().map(|l| l.to_string()).collect();
        let openers = vec![opener; links.len()];
        PickerSession::from_catalog(links, &openers, catalog)
    }

    #[test]
    fn alt_opens_privately_and_a_browser_without_it_keeps_the_picker() {
        let mut s = open(&["https://a.com/"], &browsers(vec![], false), None);
        let alt =
            |k: &str| PickerInput::Key(KeyPress { key: k.into(), ctrl: false, alt: true, shift: false, meta: false });
        for input in [alt("1"), alt("Enter"), PickerInput::Click { row: 0, alt: true }] {
            assert!(matches!(&s.handle(input).unwrap()[1], PickerEffect::OpenPrivately(_, t) if t.id == "chrome"));
        }
        assert_eq!(s.handle(alt("2")), Some(vec![]));
        assert_eq!(s.without_private_window.as_deref(), Some("opera"));
        // The notice goes with the selection.
        s.handle(PickerInput::Key(KeyPress {
            key: "ArrowDown".into(),
            ctrl: false,
            alt: false,
            shift: false,
            meta: false,
        }));
        assert_eq!(s.without_private_window, None);
    }

    #[test]
    fn a_ticked_always_makes_the_choice_a_rule() {
        let safe = "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fa.com%2Fx";
        let mut s = open(&["https://a.com/", safe], &browsers(vec![], false), None);
        assert_eq!(s.always_host.as_deref(), Some("a.com"));
        assert_eq!(s.handle(PickerInput::Click { row: 1, alt: false }).unwrap().len(), 2);
        s.handle(PickerInput::AlwaysButton);
        assert!(s.always);
        let effects = s.handle(PickerInput::Click { row: 1, alt: false }).unwrap();
        assert!(matches!(&effects[1], PickerEffect::Open(links, _) if links[1] == safe), "the Safe Link itself opens");
        assert!(
            matches!(&effects[2], PickerEffect::AddRule { host, target } if host == "a.com" && target.id == "opera")
        );
        assert_eq!(
            s.handle(PickerInput::Click { row: 0, alt: true }).unwrap().len(),
            2,
            "a private choice makes no rule"
        );
        s.add(vec!["https://a.com/more".into()], None);
        assert!(s.always);
        s.add(vec!["https://b.com/".into()], None);
        assert!(!s.always && s.always_host.is_none());
        let ctrl_d = PickerInput::Key(KeyPress { key: "d".into(), ctrl: true, alt: false, shift: false, meta: false });
        assert_eq!(s.handle(ctrl_d), Some(vec![]));
        assert!(!s.always);
    }

    #[test]
    fn always_is_offered_only_where_a_rule_for_the_host_would_decide() {
        let none = |links: &[&str], c: &CatalogState, o| open(links, c, o).always_host.is_none();
        assert!(none(&["https://a.com/", "https://b.com/"], &browsers(vec![], false), None));
        assert!(none(&["file:///C:/x.html"], &browsers(vec![], false), None));
        assert!(none(&["https://a.com/"], &browsers(vec![], true), None));
        // A rule for the opener whose target is gone would still come before one for the host.
        let gone = browsers(vec![Rule { app: Some("chat.exe".into()), host: None, target: "gone".into() }], false);
        assert!(none(&["https://a.com/"], &gone, Some("chat.exe")));
        assert!(!none(&["https://a.com/"], &gone, Some("mail.exe")));
    }

    #[test]
    fn empty_picker() {
        let mut s = PickerSession::new(vec!["https://a.com/".into()], vec![], Some(0), false);
        assert_eq!(s.default_row, None);
        assert_eq!(s.handle(key("Enter")), Some(vec![]));
        assert_eq!(s.handle(PickerInput::SettingsButton), Some(vec![PickerEffect::Close, PickerEffect::OpenSettings]));
    }
}
