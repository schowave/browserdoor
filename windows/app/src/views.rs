//! What the windows get to render (mirrors windows/ui/src/lib/api.ts).

use browserdoor_core::badge::{self, ProfileBadge};
use browserdoor_core::link_display::LinkDisplay;
use browserdoor_core::target::Rgb;
use browserdoor_core::{CatalogState, Opener, PickerSession, Target, TargetKind, paths, safe_links};
use serde::Serialize;

use crate::app::AppState;
use crate::i18n::tv;
use crate::{prefs, registry, system, updates};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BadgeView {
    letter: String,
    color: Rgb,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IconView {
    image: Option<String>,
    emoji: Option<String>,
    initial: Option<String>,
    color: Option<Rgb>,
    badge: Option<BadgeView>,
}

fn icon(state: &AppState, target: &Target, label: &str, badge: Option<&ProfileBadge>) -> IconView {
    let badge = badge.map(|b| BadgeView { letter: b.letter.clone(), color: b.color });
    match &target.kind {
        TargetKind::ZenSpace { icon, color, .. } => IconView {
            image: None,
            emoji: icon.clone(),
            initial: Some(badge::initial(label)),
            color: *color,
            badge: None,
        },
        other => IconView { image: state.icons.get(other.exe()), emoji: None, initial: None, color: None, badge },
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LinkView {
    primary: String,
    secondary: String,
    line: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PickerEntryView {
    id: String,
    label: String,
    hotkey: Option<String>,
    icon: IconView,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PickerView {
    links: Vec<LinkView>,
    entries: Vec<PickerEntryView>,
    selection: usize,
    default_row: Option<usize>,
    copied: bool,
    /// The host "Always open … here" makes a rule for; None hides it.
    always_host: Option<String>,
    always: bool,
    /// The target last picked with Alt whose browser has no private window Browserdoor can open.
    without_private_window: Option<String>,
    /// Some target can open a private window, so the hint about Alt makes sense.
    can_open_privately: bool,
    config_unreadable: bool,
    zen_override: bool,
    /// The apps the links came from, by name ("from …"); None if unknown.
    from: Option<String>,
    /// Each of those apps with its App IDs, for the tooltip.
    from_title: Option<String>,
    accent: String,
}

fn home() -> String {
    std::env::var("USERPROFILE").unwrap_or_default()
}

pub fn picker(state: &AppState, session: &PickerSession, openers: &[Opener]) -> PickerView {
    let home = home();
    PickerView {
        links: session
            .links
            .iter()
            .map(|l| {
                // A Safe Link shows where it leads (SPEC 4.3); the tooltip says that it opens as it came.
                let d = LinkDisplay::new(&safe_links::destination(l), &home);
                let line = format!("{}{}", d.primary, d.secondary);
                let line = if safe_links::is_wrapped(l) {
                    tv("{v} (opens through Microsoft Safe Links)", &line)
                } else {
                    line
                };
                LinkView { line, primary: d.primary, secondary: d.secondary }
            })
            .collect(),
        entries: session
            .entries
            .iter()
            .map(|e| PickerEntryView {
                id: e.target.id.clone(),
                label: e.label.clone(),
                hotkey: e.hotkey.map(String::from),
                icon: icon(state, &e.target, &e.label, session.badges.get(&e.target.id)),
            })
            .collect(),
        selection: session.selection,
        default_row: session.default_row,
        copied: session.copied,
        always_host: session.always_host.clone().filter(|_| !session.entries.is_empty()),
        always: session.always,
        without_private_window: session.without_private_window.clone(),
        can_open_privately: session.entries.iter().any(|e| e.target.opens_privately()),
        config_unreadable: session.config_is_unreadable,
        zen_override: session.zen_override,
        from: (!openers.is_empty()).then(|| openers.iter().map(|o| o.name.as_str()).collect::<Vec<_>>().join(", ")),
        from_title: (!openers.is_empty()).then(|| {
            openers.iter().map(|o| format!("{} ({})", o.name, o.app_ids.join(", "))).collect::<Vec<_>>().join("\n")
        }),
        accent: registry::accent_color(),
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TargetRowView {
    id: String,
    name: String,
    label: Option<String>,
    display_name: String,
    hotkey: Option<String>,
    effective_key: Option<String>,
    hidden: bool,
    is_default: bool,
    extra_app: Option<String>,
    icon: IconView,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExtraAppView {
    exe: String,
    name: String,
}

/// One rule (SPEC 4.1): the app it is for, its host as the config has it, and its target.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleView {
    /// Its place in the list; edits name the rule by it.
    index: usize,
    /// The `.exe` path of the app it is for; None for any app.
    app: Option<String>,
    app_name: Option<String>,
    app_icon: Option<String>,
    /// None for any host.
    host: Option<String>,
    target: String,
    /// The target's name; None if it isn't discovered right now.
    target_name: Option<String>,
    /// False for a rule written by hand that matches no link, until it is edited.
    can_match: bool,
}

/// An app a rule can be for, as the Rules pane's menus offer it.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleAppView {
    /// The `.exe` path (the App ID).
    id: String,
    name: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SettingsView {
    version: String,
    is_default_browser: bool,
    autostart: bool,
    autostart_error: Option<String>,
    show_in_tray: bool,
    check_automatically: bool,
    update: updates::Status,
    rows: Vec<TargetRowView>,
    unlisted_extra_apps: Vec<ExtraAppView>,
    rules: Vec<RuleView>,
    /// The apps the Rules pane's menus offer: those in rules, recent openers and chosen ones, by name.
    rule_apps: Vec<RuleAppView>,
    zen_profile_path: Option<String>,
    config_path: String,
    config_unreadable: bool,
    /// Zen's default route for links from other apps overrides the space (SPEC 3.1); the Targets tab offers to fix it.
    zen_override: bool,
    accent: String,
}

pub fn settings(state: &AppState, catalog: &CatalogState, autostart_error: Option<String>) -> SettingsView {
    let keys = catalog.effective_keys();
    let entries = catalog.picker_entries();
    let badges = ProfileBadge::badges(&entries.iter().map(|e| (&e.target, e.label.as_str())).collect::<Vec<_>>());
    let prefs = state.prefs.lock().map(|p| p.clone()).unwrap_or_default();
    SettingsView {
        version: system::version().to_string(),
        is_default_browser: registry::is_default_browser(),
        autostart: registry::autostart_enabled(),
        autostart_error,
        show_in_tray: prefs.show_in_tray,
        check_automatically: prefs.update.check_automatically,
        update: state.update.lock().map(|u| u.clone()).unwrap_or(updates::Status::Idle),
        rows: catalog
            .rows
            .iter()
            .map(|r| TargetRowView {
                id: r.target.id.clone(),
                name: r.target.name.clone(),
                label: r.label.clone(),
                display_name: r.display_name().to_string(),
                hotkey: r.hotkey.map(String::from),
                effective_key: keys.iter().find(|(id, _)| *id == r.target.id).map(|(_, k)| k.to_string()),
                hidden: r.hidden,
                is_default: catalog.default_target.as_deref() == Some(r.target.id.as_str()),
                extra_app: catalog.extra_app_for_target(&r.target.id),
                icon: icon(state, &r.target, r.display_name(), badges.get(&r.target.id)),
            })
            .collect(),
        unlisted_extra_apps: catalog
            .unlisted_extra_apps()
            .into_iter()
            .map(|exe| ExtraAppView { name: paths::file_name(&exe).to_string(), exe })
            .collect(),
        rules: catalog
            .rule_rows()
            .into_iter()
            .map(|r| RuleView {
                index: r.index,
                app_name: r.app.as_deref().map(system::exe_name),
                app_icon: r.app.as_deref().and_then(|exe| state.icons.get(exe)),
                app: r.app,
                host: r.host,
                target: r.target_id,
                target_name: r.target_name,
                can_match: r.can_match,
            })
            .collect(),
        rule_apps: rule_apps(state, catalog),
        zen_profile_path: catalog.zen_profile_path.clone(),
        config_path: prefs::config_path().display().to_string(),
        config_unreadable: catalog.config_is_unreadable,
        zen_override: catalog.zen_override.is_some(),
        accent: registry::accent_color(),
    }
}

/// The apps a rule can be for: the apps links came from lately, those rules name and the programs
/// chosen in the pane, each once (paths compared ignoring case; the page picks an entry the same
/// way), sorted by name. A recent opener comes first for the name its running program gave.
fn rule_apps(state: &AppState, catalog: &CatalogState) -> Vec<RuleAppView> {
    let recent = state.recent_openers.lock().map(|r| r.clone()).unwrap_or_default();
    let chosen = state.chosen_rule_apps.lock().map(|c| c.clone()).unwrap_or_default();
    let mut apps: Vec<RuleAppView> = Vec::new();
    let named = catalog.rules.iter().filter_map(|r| r.app.clone()).map(|exe| (system::exe_name(&exe), exe));
    let recent = recent.into_iter().filter_map(|o| o.app_ids.first().map(|exe| (o.name.clone(), exe.clone())));
    let chosen = chosen.into_iter().map(|exe| (system::exe_name(&exe), exe));
    for (name, id) in recent.chain(named).chain(chosen) {
        if !apps.iter().any(|a| a.id.eq_ignore_ascii_case(&id)) {
            apps.push(RuleAppView { id, name });
        }
    }
    apps.sort_by_key(|a| a.name.to_lowercase());
    apps
}
