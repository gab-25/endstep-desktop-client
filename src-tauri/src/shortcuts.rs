//! Schermo intero e menu nativo di macOS.
//!
//! Su Linux e Windows non c'è barra dei menu: le scorciatoie arrivano da
//! `scripts/shortcuts.js`. Il menu è costruito solo su macOS, ma il codice
//! compila ovunque così viene verificato anche nelle build Linux.

use std::sync::Mutex;
use tauri::{
    menu::{AboutMetadata, Menu, MenuEvent, MenuItem, PredefinedMenuItem, Submenu},
    AppHandle, Manager, Runtime, WebviewWindow,
};

/// Attiva o disattiva lo schermo intero della finestra.
#[tauri::command]
pub fn toggle_fullscreen<R: Runtime>(window: WebviewWindow<R>) -> Result<(), String> {
    let fullscreen = window.is_fullscreen().map_err(|e| e.to_string())?;
    window.set_fullscreen(!fullscreen).map_err(|e| e.to_string())
}

/// Id della voce di menu "Check for Updates…" (gestita in lib.rs con updates::check_for_updates).
pub const CHECK_UPDATES_ID: &str = "check_updates";

const ZOOM_STEP: f64 = 0.1;
const ZOOM_MIN: f64 = 0.5;
const ZOOM_MAX: f64 = 3.0;

/// URL di destinazione delle voci di navigazione del menu (assoluti, validi anche fuori da endstep.cc).
pub fn menu_target(id: &str) -> Option<&'static str> {
    match id {
        "go_play" => Some("https://endstep.cc/"),
        "go_decks" => Some("https://endstep.cc/decks"),
        "go_cubes" => Some("https://endstep.cc/cubes"),
        _ => None,
    }
}

/// Livello di zoom corrente (solo per le voci di menu macOS).
pub struct Zoom(pub Mutex<f64>);

impl Default for Zoom {
    fn default() -> Self {
        Self(Mutex::new(1.0))
    }
}

/// Nuovo livello di zoom dopo un passo `delta` (0 = ripristina), limitato a [0.5, 3.0].
pub fn next_zoom(current: f64, delta: f64) -> f64 {
    if delta == 0.0 {
        return 1.0;
    }
    // Arrotonda al decimo per non accumulare errori di virgola mobile.
    let next = ((current + delta) * 10.0).round() / 10.0;
    next.clamp(ZOOM_MIN, ZOOM_MAX)
}

#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub fn build_menu<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<Menu<R>> {
    let about = PredefinedMenuItem::about(
        app,
        Some("About Endstep"),
        Some(AboutMetadata {
            name: Some("Endstep".into()),
            version: Some(app.package_info().version.to_string()),
            comments: Some("Unofficial client, not affiliated with Endstep.".into()),
            ..Default::default()
        }),
    )?;
    let app_menu = Submenu::with_items(
        app,
        "Endstep",
        true,
        &[
            &about,
            &MenuItem::with_id(app, CHECK_UPDATES_ID, "Check for Updates…", true, None::<&str>)?,
            &PredefinedMenuItem::separator(app)?,
            &MenuItem::with_id(app, "go_play", "Play", true, Some("CmdOrCtrl+1"))?,
            &MenuItem::with_id(app, "go_decks", "Decks", true, Some("CmdOrCtrl+2"))?,
            &MenuItem::with_id(app, "go_cubes", "Cubes", true, Some("CmdOrCtrl+3"))?,
            &MenuItem::with_id(app, "reload", "Reload", true, Some("CmdOrCtrl+R"))?,
            &PredefinedMenuItem::separator(app)?,
            &PredefinedMenuItem::quit(app, None)?,
        ],
    )?;
    let edit_menu = Submenu::with_items(
        app,
        "Edit",
        true,
        &[
            &PredefinedMenuItem::undo(app, None)?,
            &PredefinedMenuItem::redo(app, None)?,
            &PredefinedMenuItem::separator(app)?,
            &PredefinedMenuItem::cut(app, None)?,
            &PredefinedMenuItem::copy(app, None)?,
            &PredefinedMenuItem::paste(app, None)?,
            &PredefinedMenuItem::select_all(app, None)?,
        ],
    )?;
    let view_menu = Submenu::with_items(
        app,
        "View",
        true,
        &[
            &MenuItem::with_id(app, "fullscreen", "Toggle Full Screen", true, Some("Ctrl+Cmd+F"))?,
            &PredefinedMenuItem::separator(app)?,
            &MenuItem::with_id(app, "zoom_in", "Zoom In", true, Some("CmdOrCtrl+="))?,
            &MenuItem::with_id(app, "zoom_out", "Zoom Out", true, Some("CmdOrCtrl+-"))?,
            &MenuItem::with_id(app, "zoom_reset", "Actual Size", true, Some("CmdOrCtrl+0"))?,
        ],
    )?;
    let help_menu = Submenu::with_items(
        app,
        "Help",
        true,
        &[&MenuItem::with_id(app, "open_site", "Open endstep.cc in Browser", true, None::<&str>)?],
    )?;
    Menu::with_items(app, &[&app_menu, &edit_menu, &view_menu, &help_menu])
}

/// Gestisce le voci di menu personalizzate (macOS).
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub fn handle_menu_event<R: Runtime>(app: &AppHandle<R>, event: MenuEvent) {
    let Some(window) = app.get_webview_window(crate::MAIN_LABEL) else { return };
    if let Some(target) = menu_target(event.id().as_ref()) {
        if let Ok(url) = target.parse() {
            let _ = window.navigate(url);
        }
        return;
    }
    let zoom = |delta: f64| {
        let state = app.state::<Zoom>();
        let mut level = state.0.lock().unwrap();
        *level = next_zoom(*level, delta);
        let _ = window.set_zoom(*level);
    };
    match event.id().as_ref() {
        "reload" => {
            let _ = window.reload();
        }
        "fullscreen" => {
            let _ = toggle_fullscreen(window.clone());
        }
        "zoom_in" => zoom(ZOOM_STEP),
        "zoom_out" => zoom(-ZOOM_STEP),
        "zoom_reset" => zoom(0.0),
        "open_site" => {
            use tauri_plugin_opener::OpenerExt;
            let _ = app.opener().open_url("https://endstep.cc/", None::<&str>);
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn menu_navigation_uses_absolute_endstep_urls() {
        assert_eq!(menu_target("go_play"), Some("https://endstep.cc/"));
        assert_eq!(menu_target("go_decks"), Some("https://endstep.cc/decks"));
        assert_eq!(menu_target("go_cubes"), Some("https://endstep.cc/cubes"));
        assert_eq!(menu_target("reload"), None);
    }

    #[test]
    fn zoom_steps_and_clamps() {
        assert_eq!(next_zoom(1.0, ZOOM_STEP), 1.1);
        assert_eq!(next_zoom(1.0, -ZOOM_STEP), 0.9);
        assert_eq!(next_zoom(0.5, -ZOOM_STEP), 0.5);
        assert_eq!(next_zoom(3.0, ZOOM_STEP), 3.0);
        assert_eq!(next_zoom(2.3, 0.0), 1.0);
    }
}
