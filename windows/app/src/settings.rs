//! The settings window (SPEC 6.3, Windows): General, Targets, Domains, Advanced. Every edit goes
//! through the target catalog and is saved at once.

use browserdoor_core::{CatalogState, TargetCatalog, domain_rules};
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
        .min_inner_size(520.0, 420.0)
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
pub struct DomainRuleResult {
    view: SettingsView,
    /// The host the rule is for; None if the input names no host (then nothing changed).
    domain: Option<String>,
}

/// Sends links to the host `domain` names (a host, or a pasted link) to `target`, in place of any
/// rule for that host (SPEC 4.1). Input that names no host changes and saves nothing.
#[tauri::command]
pub fn settings_set_domain_rule(app: AppHandle, domain: String, target: String) -> DomainRuleResult {
    if domain_rules::normalize(&domain).is_none() {
        return DomainRuleResult { view: view(&app, None), domain: None };
    }
    let mut host = None;
    let view = edit(&app, |c| host = c.set_domain_rule(&domain, &target));
    DomainRuleResult { view, domain: host }
}

#[tauri::command]
pub fn settings_remove_domain_rule(app: AppHandle, domain: String) -> SettingsView {
    edit(&app, |c| c.remove_domain_rule(&domain))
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
pub async fn settings_turn_off_little_zen(app: AppHandle) -> SettingsView {
    // Decide on a fresh look at Zen's routing file, not on the state the window last showed.
    if let Ok(mut c) = app.state::<AppState>().catalog.lock() {
        *c = None;
    }
    let Some(little_zen) = with_catalog(&app, |c| c.little_zen.clone()) else { return view(&app, None) };
    if system::is_running(&little_zen.exe) {
        app.dialog()
            .message(t("Zen keeps this setting while it runs and would write its own back. Quit Zen, then click “Turn Off Little Zen…” again."))
            .title(t("Quit Zen First"))
            .blocking_show();
        return view(&app, None);
    }
    let confirmed = app
        .dialog()
        .message(t("Zen opens links from other apps in Little Zen, a small window that ignores the space you pick in Browserdoor. Browserdoor sets Zen's “Default route for external links” to “Most recent space”; your routes in Zen stay as they are. You can change it back in Zen under Library → Routing."))
        .title(t("Turn Off Little Zen?"))
        .buttons(MessageDialogButtons::OkCancelCustom(t("Turn Off"), t("Cancel")))
        .blocking_show();
    if !confirmed {
        return view(&app, None);
    }
    let env = env();
    if let Err(e) =
        (TargetCatalog { environment: &env, config_path: prefs::config_path() }).turn_off_little_zen(&little_zen)
    {
        system::log(&format!("turning off Little Zen failed: {e}"));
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
