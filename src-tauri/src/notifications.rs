//! Notifiche di sistema per conto della pagina (vedi `scripts/notification-shim.js`).
//!
//! - Linux: `notify-rust`, con gestione del clic (porta in primo piano la finestra e
//!   chiama l'`onclick` della pagina) e sostituzione delle notifiche con lo stesso tag.
//! - macOS e Windows: `tauri-plugin-notification`, senza gestione del clic.

use tauri::{AppHandle, Runtime};

/// Comando chiamato dallo shim per ogni `new Notification(...)` della pagina.
#[tauri::command]
pub fn show_notification<R: Runtime>(
    app: AppHandle<R>,
    id: u32,
    title: String,
    body: Option<String>,
    tag: Option<String>,
) -> Result<(), String> {
    platform::show(app, Some(id), title, body.unwrap_or_default(), tag)
}

/// Notifica semplice generata dall'app (es. download completato), senza clic verso la pagina.
#[allow(dead_code)] // usata dai download (Task 5)
pub fn notify_simple<R: Runtime>(app: &AppHandle<R>, title: &str, body: &str) {
    if let Err(err) = platform::show(app.clone(), None, title.to_owned(), body.to_owned(), None) {
        eprintln!("notifica non mostrata: {err}");
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use std::{collections::HashMap, path::PathBuf, sync::Mutex};
    use tauri::{AppHandle, Manager, Runtime};

    /// Ultimo id di sistema per ciascun tag, per sostituire invece di accumulare.
    #[derive(Default)]
    pub struct TagIds(Mutex<HashMap<String, u32>>);

    const ICON_PNG: &[u8] = include_bytes!("../icons/128x128.png");

    /// Scrive l'icona nella cache dell'app (una volta) e ne restituisce il percorso.
    fn icon_path<R: Runtime>(app: &AppHandle<R>) -> Option<PathBuf> {
        let path = app.path().app_cache_dir().ok()?.join("notification-icon.png");
        if !path.exists() {
            std::fs::create_dir_all(path.parent()?).ok()?;
            std::fs::write(&path, ICON_PNG).ok()?;
        }
        Some(path)
    }

    pub fn show<R: Runtime>(
        app: AppHandle<R>,
        page_id: Option<u32>,
        title: String,
        body: String,
        tag: Option<String>,
    ) -> Result<(), String> {
        // D-Bus e l'attesa del clic bloccano: tutto su un thread dedicato.
        std::thread::spawn(move || {
            let mut n = notify_rust::Notification::new();
            n.summary(&title).body(&body).appname("Endstep");
            if let Some(icon) = icon_path(&app) {
                n.icon(&icon.to_string_lossy());
            }
            if page_id.is_some() {
                n.action("default", "Open");
            }
            if let Some(tag) = &tag {
                let previous = app.state::<TagIds>().0.lock().unwrap().get(tag).copied();
                if let Some(previous) = previous {
                    n.id(previous);
                }
            }

            let handle = match n.show() {
                Ok(handle) => handle,
                Err(err) => {
                    eprintln!("notifica non mostrata: {err}");
                    return;
                }
            };
            if let Some(tag) = tag {
                app.state::<TagIds>().0.lock().unwrap().insert(tag, handle.id());
            }
            let Some(page_id) = page_id else { return };

            handle.wait_for_action(|action| {
                if action != "default" {
                    return;
                }
                if let Some(window) = app.get_webview_window(crate::MAIN_LABEL) {
                    let _ = window.unminimize();
                    let _ = window.show();
                    let _ = window.set_focus();
                    let _ = window.eval(format!(
                        "window.__endstepNotificationClick && window.__endstepNotificationClick({page_id})"
                    ));
                }
            });
        });
        Ok(())
    }

    pub fn init<R: Runtime>() -> tauri::plugin::TauriPlugin<R> {
        tauri::plugin::Builder::new("endstep-notifications")
            .setup(|app, _api| {
                app.manage(TagIds::default());
                Ok(())
            })
            .build()
    }
}

#[cfg(not(target_os = "linux"))]
mod platform {
    use tauri::{AppHandle, Runtime};
    use tauri_plugin_notification::NotificationExt;

    pub fn show<R: Runtime>(
        app: AppHandle<R>,
        _page_id: Option<u32>,
        title: String,
        body: String,
        _tag: Option<String>,
    ) -> Result<(), String> {
        app.notification()
            .builder()
            .title(title)
            .body(body)
            .show()
            .map_err(|e| e.to_string())
    }

    pub fn init<R: Runtime>() -> tauri::plugin::TauriPlugin<R> {
        tauri_plugin_notification::init()
    }
}

/// Plugin da registrare nel builder: stato dei tag su Linux, plugin ufficiale altrove.
pub fn init<R: Runtime>() -> tauri::plugin::TauriPlugin<R> {
    platform::init()
}
