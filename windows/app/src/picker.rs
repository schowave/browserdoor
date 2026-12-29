//! The picker window (SPEC 4, Windows): created hidden at startup so it appears without a
//! WebView2 cold start, shown at the mouse for every link, hidden again after a choice.

use browserdoor_core::direct_open::{self, Decision, Held};
use browserdoor_core::picker::PickerInput;
use browserdoor_core::{DirectOpen, LinkOpener, Opener, PickerEffect, PickerSession, TargetCatalog, placement};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindowBuilder, WindowEvent,
};
use tauri_plugin_clipboard_manager::ClipboardExt;
use tauri_plugin_dialog::{DialogExt, MessageDialogKind};

use crate::app::AppState;
use crate::i18n::tv;
use crate::views::{self, PickerView};
use crate::{prefs, settings, system};

pub const LABEL: &str = "picker";
const WIDTH: f64 = 380.0;

#[derive(Default)]
pub struct PickerState {
    pub session: Option<PickerSession>,
    /// The mouse position the picker opened at, and the monitor's work area and scale.
    anchor: Option<((i32, i32), placement::Rect, f64)>,
    /// Links that the rules send to one target, waiting for more (`hold`).
    direct: DirectOpen,
    /// The apps the open picker's links came from, each once.
    openers: Vec<Opener>,
}

impl PickerState {
    fn add_openers(&mut self, openers: impl IntoIterator<Item = Option<Opener>>) {
        for opener in openers.into_iter().flatten() {
            if !self.openers.contains(&opener) {
                self.openers.push(opener);
            }
        }
    }
}

pub fn create_window(app: &AppHandle) -> tauri::Result<()> {
    let window = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("picker.html".into()))
        .title("Browserdoor")
        .inner_size(WIDTH, 300.0)
        .decorations(false)
        .resizable(false)
        .maximizable(false)
        .minimizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .visible(false)
        .shadow(true)
        .transparent(true)
        .effects(tauri::window::EffectsBuilder::new().effect(tauri::window::Effect::Acrylic).build())
        .build()?;
    let handle = app.clone();
    window.on_window_event(move |event| match event {
        WindowEvent::Focused(false) => {
            let is_open = handle.state::<AppState>().picker.lock().map(|p| p.session.is_some()).unwrap_or(false);
            if is_open {
                let _ = input(&handle, PickerInput::LostFocus);
            }
        }
        // Alt+F4 closes the picker like Esc; the window itself stays for the next link.
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            let _ = input(&handle, PickerInput::LostFocus);
            if let Some(w) = handle.get_webview_window(LABEL) {
                let _ = w.hide();
            }
        }
        _ => {}
    });
    Ok(())
}

/// Links arrived from `opener` (if known): a new picker at the mouse, or more links for the open
/// one. Links that the rules all send to one target open there instead, without the picker
/// (SPEC 4.1).
pub fn present(app: &AppHandle, links: Vec<String>, opener: Option<Opener>) {
    let state = app.state::<AppState>();
    let Some(window) = app.get_webview_window(LABEL) else { return };
    let view = {
        let Ok(mut guard) = state.picker.lock() else { return };
        let picker = &mut *guard;
        if picker.session.is_some() {
            let Some(session) = picker.session.as_mut() else { return };
            session.add(links, opener.as_ref());
            picker.add_openers([opener]);
            let Some(session) = picker.session.as_ref() else { return };
            let view = views::picker(&state, session, &picker.openers);
            drop(guard);
            let _ = window.emit_to(LABEL, "picker-state", &view);
            let _ = window.set_focus();
            return;
        }
        // Discovery runs every time the picker opens, so new Zen spaces and profiles show up; links
        // that join held ones are matched against the catalog those were.
        let decision = picker.direct.arrive(links, opener, || {
            let env = system::WinEnv::new();
            TargetCatalog { environment: &env, config_path: prefs::config_path() }.load()
        });
        let (links, openers, catalog) = match decision {
            Decision::Picker { links, openers, catalog } => {
                picker.openers.clear();
                picker.add_openers(openers.iter().cloned());
                (links, openers, catalog)
            }
            Decision::Hold { number } => {
                drop(guard);
                hold(app.clone(), number);
                return;
            }
        };
        let session = PickerSession::from_catalog(links, &openers, &catalog);
        let view = views::picker(&state, &session, &picker.openers);
        let anchor = system::mouse_and_work_area();
        picker.anchor = Some(anchor);
        let height = estimated_height(&session, !picker.openers.is_empty());
        place(&window, anchor, height);
        picker.session = Some(session);
        view
    };
    let _ = window.emit_to(LABEL, "picker-state", &view);
    let _ = window.show();
    let _ = window.set_focus();
    if !window.is_focused().unwrap_or(false) {
        // Windows refused the foreground: blink in the taskbar instead of opening without focus.
        let _ = window.request_user_attention(Some(tauri::UserAttentionType::Critical));
    }
}

/// Opens the held links in their target once no more links have come for `direct_open::WINDOW`.
/// Links sent together arrive one at a time, and a picker shown for the next one would close as
/// soon as the browser takes the focus, losing its links.
fn hold(app: AppHandle, number: u64) {
    std::thread::spawn(move || {
        std::thread::sleep(direct_open::WINDOW);
        let state = app.state::<AppState>();
        let held = state.picker.lock().unwrap_or_else(|e| e.into_inner()).direct.expire(number);
        open_held(held);
    });
}

/// Browserdoor quits: links waiting for `hold` open now instead of being lost.
pub fn flush(app: &AppHandle) {
    let state = app.state::<AppState>();
    let held = state.picker.lock().unwrap_or_else(|e| e.into_inner()).direct.flush();
    open_held(held);
}

/// As a choice in the picker would, with the window left alone; called without the lock held.
fn open_held(held: Option<Held>) {
    if let Some(held) = held {
        LinkOpener { port: &system::WinLaunch }.open(&held.links, &held.target);
    }
}

/// The picker's logical height before the page reports its real one: header, the "from …" line
/// if an opener is known (`from`), notices, rows and the Copy URL bar.
fn estimated_height(session: &PickerSession, from: bool) -> f64 {
    let rows = if session.entries.is_empty() { 2.4 } else { session.entries.len() as f64 };
    let notice = if session.config_is_unreadable { 34.0 } else { 0.0 } + if session.zen_override { 34.0 } else { 0.0 };
    // The "from" line: 12 px text, about 16 px high, pulled up 4 px under the header.
    let from = if from { 12.0 } else { 0.0 };
    let always = if session.always_host.is_some() { 26.0 } else { 0.0 };
    8.0 + 40.0 + from + notice + always + 6.0 + rows * 40.0 + 44.0
}

fn place(window: &tauri::WebviewWindow, anchor: ((i32, i32), placement::Rect, f64), logical_height: f64) {
    let (mouse, work, scale) = anchor;
    let max = (work.height as f64 / scale) - 16.0;
    let size = ((WIDTH * scale).round() as i32, (logical_height.min(max) * scale).round() as i32);
    let (x, y) = placement::origin(mouse, size, work, scale);
    let _ = window.set_size(PhysicalSize::new(size.0 as u32, size.1 as u32));
    let _ = window.set_position(PhysicalPosition::new(x, y));
}

/// "Always open … here": saves the rule. The links are already open, so a failure only needs
/// saying. An open settings window takes the change over instead of writing its older copy.
fn add_rule(app: &AppHandle, host: &str, target: &str) {
    let env = system::WinEnv::new();
    match (TargetCatalog { environment: &env, config_path: prefs::config_path() }).add_rule(host, target) {
        Ok(()) => settings::config_changed(app),
        Err(e) => {
            system::log(&format!("adding a rule for {host} failed: {e}"));
            app.dialog()
                .message(tv("Couldn't save the rule for {v}.", host) + "\n\n" + &e.to_string())
                .kind(MessageDialogKind::Error)
                .title("Browserdoor")
                .show(|_| {});
        }
    }
}

fn input(app: &AppHandle, input: PickerInput) -> Option<PickerView> {
    let state = app.state::<AppState>();
    let effects = {
        let mut picker = state.picker.lock().ok()?;
        let session = picker.session.as_mut()?;
        session.handle(input)?
    };
    let mut closed = false;
    for effect in effects {
        match effect {
            PickerEffect::Close => {
                closed = true;
                if let Ok(mut picker) = state.picker.lock() {
                    picker.session = None;
                }
                if let Some(w) = app.get_webview_window(LABEL) {
                    let _ = w.hide();
                }
            }
            PickerEffect::Open(links, target) => {
                LinkOpener { port: &system::WinLaunch }.open(&links, &target);
            }
            PickerEffect::OpenPrivately(links, target) => {
                LinkOpener { port: &system::WinLaunch }.open_privately(&links, &target);
            }
            PickerEffect::AddRule { host, target } => add_rule(app, &host, &target.id),
            PickerEffect::Copy(text) => {
                let _ = app.clipboard().write_text(text);
            }
            PickerEffect::OpenSettings => settings::show(app, Some("targets")),
        }
    }
    if closed {
        return None;
    }
    let picker = state.picker.lock().ok()?;
    picker.session.as_ref().map(|s| views::picker(&state, s, &picker.openers))
}

#[tauri::command]
pub fn picker_state(app: AppHandle) -> Option<PickerView> {
    let state = app.state::<AppState>();
    let picker = state.picker.lock().ok()?;
    picker.session.as_ref().map(|s| views::picker(&state, s, &picker.openers))
}

/// Async: its effects may open the settings window, which must not be built in a sync command.
#[tauri::command]
pub async fn picker_input(app: AppHandle, input: PickerInput) -> Option<PickerView> {
    self::input(&app, input)
}

/// The page's real height (logical pixels): resize, keeping the window at the mouse.
#[tauri::command]
pub fn picker_resize(app: AppHandle, height: f64) {
    let state = app.state::<AppState>();
    let Some(anchor) = state.picker.lock().ok().and_then(|p| p.anchor) else { return };
    if let Some(window) = app.get_webview_window(LABEL) {
        place(&window, anchor, height);
    }
}
