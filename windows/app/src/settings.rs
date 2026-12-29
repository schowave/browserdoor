//! The settings window (SPEC 6.3, Windows): General, Targets, Rules, Advanced. Every edit goes
//! through the target catalog and is saved at once.

use browserdoor_core::{CatalogState, TargetCatalog, rules};
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_dialog::{DialogExt, MessageDialogButtons, MessageDialogKind};

use crate::app::AppState;
use crate::i18n::t;
use crate::views::{self, SettingsView};
use crate::{prefs, registry, system, tray, updates};

pub const LABEL: &str = "settings";

pub fn show(app: &AppHandle, tab: Option<&str>) {
    if let Some(window) = app.get_webview_window(LABEL) {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        let _ = window.emit_to(LABEL, "settings-changed", ());
        if let Some(tab) = tab {
            let _ = window.emit_to(LABEL, "settings-tab", tab);
        }
        return;
    }
    // Built on its own thread: on Windows, building a webview window from the event loop (a menu
    // or tray handler, a sync command) deadlocks; from another thread Tauri hands it over.
    let app = app.clone();
    let tab = tab.map(str::to_string);
    std::thread::spawn(move || build(&app, tab));
}

fn build(app: &AppHandle, tab: Option<String>) {
    let url = match &tab {
        Some(tab) => format!("settings.html#{tab}"),
        None => "settings.html".to_string(),
    };
    let built = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App(url.into()))
        .title(t("Browserdoor Settings"))
        .inner_size(640.0, 560.0)
        .min_inner_size(580.0, 420.0)
        .center()
        .transparent(true)
        .effects(tauri::window::EffectsBuilder::new().effect(tauri::window::Effect::Mica).build())
        .build();
    match built {
        Ok(window) => {
            let handle = app.clone();
            window.on_window_event(move |event| match event {
                // Back in front: the default browser or the config may have changed meanwhile.
                WindowEvent::Focused(true) => {
                    let _ = handle.emit_to(LABEL, "settings-changed", ());
                }
                WindowEvent::Destroyed => {
                    if let Ok(mut c) = handle.state::<AppState>().catalog.lock() {
                        *c = None;
                    }
                }
                _ => {}
            });
            let _ = window.set_focus();
        }
        Err(e) => system::log(&format!("settings window: {e}")),
    }
}

fn env() -> system::WinEnv {
    system::WinEnv::new()
}

/// The catalog being edited; loaded fresh when the window opens or after a reload.
fn with_catalog<R>(app: &AppHandle, f: impl FnOnce(&mut CatalogState) -> R) -> R {
    let state = app.state::<AppState>();
    let mut guard = state.catalog.lock().unwrap_or_else(|e| e.into_inner());
    let env = env();
    let catalog =
        guard.get_or_insert_with(|| TargetCatalog { environment: &env, config_path: prefs::config_path() }.load());
    f(catalog)
}

fn view(app: &AppHandle, autostart_error: Option<String>) -> SettingsView {
    let state = app.state::<AppState>();
    with_catalog(app, |c| views::settings(&state, c, autostart_error))
}

/// Applies an edit and saves it.
fn edit(app: &AppHandle, f: impl FnOnce(&mut CatalogState)) -> SettingsView {
    with_catalog(app, |c| {
        f(c);
        let env = env();
        match (TargetCatalog { environment: &env, config_path: prefs::config_path() }).save(c) {
            Ok(saved) => *c = saved,
            Err(e) => system::log(&format!("saving the config failed: {e}")),
        }
    });
    view(app, None)
}

/// The config file changed outside this window: forget the catalog being edited and, if the window
/// is open, have it load again.
pub fn config_changed(app: &AppHandle) {
    if let Ok(mut c) = app.state::<AppState>().catalog.lock() {
        *c = None;
    }
    let _ = app.emit_to(LABEL, "settings-changed", ());
}

#[tauri::command]
pub fn settings_state(app: AppHandle) -> SettingsView {
    // A fresh look at the system each time the window asks (it asks when it comes to the front).
    if let Ok(mut c) = app.state::<AppState>().catalog.lock() {
        *c = None;
    }
    view(&app, None)
}

#[tauri::command]
pub fn settings_rename(app: AppHandle, id: String, name: String) -> SettingsView {
    edit(&app, |c| c.rename(&id, &name))
}

#[derive(Serialize)]
pub struct HotkeyResult {
    view: SettingsView,
    previous: Option<String>,
}

#[tauri::command]
pub fn settings_set_hotkey(app: AppHandle, id: String, typed: String) -> HotkeyResult {
    let mut previous = None;
    let view = edit(&app, |c| previous = c.set_hotkey(&id, &typed));
    HotkeyResult { view, previous }
}

#[tauri::command]
pub fn settings_set_hidden(app: AppHandle, id: String, hidden: bool) -> SettingsView {
    edit(&app, |c| c.set_hidden(&id, hidden))
}

#[tauri::command]
pub fn settings_toggle_default(app: AppHandle, id: String) -> SettingsView {
    edit(&app, |c| c.toggle_default(&id))
}

#[tauri::command]
pub fn settings_move_row(app: AppHandle, from: usize, to: usize) -> SettingsView {
    edit(&app, |c| c.move_row(from, to))
}

/// `+`: pick an `.exe` (it becomes an extra app, its path the App ID).
#[tauri::command]
pub async fn settings_add_extra_app(app: AppHandle) -> SettingsView {
    let picked = app.dialog().file().add_filter("Programs", &["exe"]).blocking_pick_file();
    match picked.and_then(|p| p.into_path().ok()) {
        Some(path) => edit(&app, |c| c.add_extra_apps(&[path.display().to_string()])),
        None => view(&app, None),
    }
}

#[tauri::command]
pub fn settings_remove_extra_app(app: AppHandle, exe: String) -> SettingsView {
    edit(&app, |c| c.remove_extra_app(&exe))
}

#[derive(Serialize)]
pub struct RuleResult {
    view: SettingsView,
    /// The rule's index afterwards; None if refused (then nothing changed or was saved).
    index: Option<usize>,
}

/// Applies a rule edit that may be refused; saves only if it wasn't.
fn rule_edit(app: &AppHandle, f: impl FnOnce(&mut CatalogState) -> Option<usize>) -> RuleResult {
    let mut edited = with_catalog(app, |c| c.clone());
    match f(&mut edited) {
        Some(index) => RuleResult { view: edit(app, |c| *c = edited), index: Some(index) },
        None => RuleResult { view: view(app, None), index: None },
    }
}

/// Sends links from `app` (an `.exe` path; None for any app) to the host `host` names (a host, or a
/// pasted link; empty for any host) to `target`, in place of any rule for the same app and host
/// (SPEC 4.1).
#[tauri::command]
pub fn settings_set_rule(app: AppHandle, rule_app: Option<String>, host: String, target: String) -> RuleResult {
    rule_edit(&app, |c| c.set_rule(rule_app.as_deref(), &host, &target))
}

/// Changes the app and host of the rule at `index`, keeping its target.
#[tauri::command]
pub fn settings_edit_rule(app: AppHandle, index: usize, rule_app: Option<String>, host: String) -> RuleResult {
    rule_edit(&app, |c| c.edit_rule(index, rule_app.as_deref(), &host))
}

#[tauri::command]
pub fn settings_set_rule_target(app: AppHandle, index: usize, target: String) -> SettingsView {
    edit(&app, |c| c.set_rule_target(index, &target))
}

#[tauri::command]
pub fn settings_remove_rule(app: AppHandle, index: usize) -> SettingsView {
    edit(&app, |c| c.remove_rule(index))
}

#[derive(Serialize)]
pub struct PickedApp {
    view: SettingsView,
    /// The program's path; None if cancelled.
    app: Option<String>,
}

/// "Choose Program…" in the Rules pane: an `.exe` a rule can be for, offered from then on.
#[tauri::command]
pub async fn settings_pick_rule_app(app: AppHandle) -> PickedApp {
    let picked = app.dialog().file().add_filter("Programs", &["exe"]).blocking_pick_file();
    // A program in a versioned folder stands for its app across updates (SPEC 4.2).
    let exe = picked.and_then(|p| p.into_path().ok()).map(|p| rules::app_id(&p.display().to_string()));
    if let Some(exe) = &exe {
        let state = app.state::<AppState>();
        let mut chosen = state.chosen_rule_apps.lock().unwrap_or_else(|e| e.into_inner());
        if !chosen.iter().any(|c| c.eq_ignore_ascii_case(exe)) {
            chosen.push(exe.clone());
        }
    }
    PickedApp { view: view(&app, None), app: exe }
}

#[tauri::command]
pub fn settings_set_zen_profile(app: AppHandle, path: Option<String>) -> SettingsView {
    edit(&app, |c| c.set_zen_profile(path.as_deref()))
}

#[tauri::command]
pub async fn settings_pick_zen_profile(app: AppHandle) -> SettingsView {
    let start = std::env::var("APPDATA").map(|a| std::path::PathBuf::from(a).join("zen").join("Profiles")).ok();
    let mut dialog = app.dialog().file();
    if let Some(dir) = start.filter(|d| d.is_dir()) {
        dialog = dialog.set_directory(dir);
    }
    match dialog.blocking_pick_folder().and_then(|p| p.into_path().ok()) {
        Some(path) => edit(&app, |c| c.set_zen_profile(Some(&path.display().to_string()))),
        None => view(&app, None),
    }
}

/// Sets Zen's default route for external links to the most recent space, after asking (SPEC 3.1).
/// While Zen runs it only asks to quit Zen: a running Zen would write its own copy back.
#[tauri::command]
pub async fn settings_remove_zen_override(app: AppHandle) -> SettingsView {
    // Decide on a fresh look at Zen's routing file, not on the state the window last showed.
    if let Ok(mut c) = app.state::<AppState>().catalog.lock() {
        *c = None;
    }
    let Some(zen_override) = with_catalog(&app, |c| c.zen_override.clone()) else { return view(&app, None) };
    if system::is_running(&zen_override.exe) {
        app.dialog()
            .message(t("Zen keeps this setting while it runs and would write its own back. Quit Zen, then click “Use the Space I Pick…” again."))
            .title(t("Quit Zen First"))
            .blocking_show();
        return view(&app, None);
    }
    let confirmed = app
        .dialog()
        .message(t("Zen opens links from other apps where its “Default route for external links” points: in Little Zen, a small window, or always in the same space. Either way it ignores the space you pick in Browserdoor. Browserdoor sets that route to “Most recent space”; your routes in Zen stay as they are. You can change it back in Zen under Library → Routing."))
        .title(t("Use the Space You Pick in Browserdoor?"))
        .buttons(MessageDialogButtons::OkCancelCustom(t("Change Setting"), t("Cancel")))
        .blocking_show();
    if !confirmed {
        return view(&app, None);
    }
    let env = env();
    if let Err(e) =
        (TargetCatalog { environment: &env, config_path: prefs::config_path() }).remove_zen_override(&zen_override)
    {
        system::log(&format!("changing Zen's default route failed: {e}"));
        app.dialog()
            .message(t("Couldn't change Zen's setting: {e}").replace("{e}", &e))
            .kind(MessageDialogKind::Error)
            .title("Browserdoor")
            .blocking_show();
    }
    settings_state(app)
}

#[tauri::command]
pub fn settings_reveal_config(app: AppHandle) {
    let path = prefs::config_path();
    if !path.exists() {
        // Write the current settings, so there is a file to show.
        let _ = edit(&app, |_| {});
    }
    system::reveal_in_explorer(&path.display().to_string());
}

#[tauri::command]
pub fn settings_make_default() {
    registry::open_default_apps_settings();
}

#[tauri::command]
pub fn settings_set_autostart(app: AppHandle, on: bool) -> SettingsView {
    let error = registry::set_autostart(&system::stable_exe(), on).err();
    view(&app, error)
}

#[tauri::command]
pub fn settings_set_show_in_tray(app: AppHandle, on: bool) -> SettingsView {
    if let Ok(mut p) = app.state::<AppState>().prefs.lock() {
        p.show_in_tray = on;
        p.save();
    }
    tray::refresh(&app);
    view(&app, None)
}

#[tauri::command]
pub fn settings_set_check_automatically(app: AppHandle, on: bool) -> SettingsView {
    if let Ok(mut p) = app.state::<AppState>().prefs.lock() {
        p.update.check_automatically = on;
        p.save();
    }
    view(&app, None)
}

#[tauri::command]
pub async fn settings_check_for_updates(app: AppHandle) -> SettingsView {
    updates::check(&app, true);
    view(&app, None)
}

#[tauri::command]
pub fn settings_update(app: AppHandle) {
    updates::run_update(&app);
}
