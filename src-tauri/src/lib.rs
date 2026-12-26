mod downloads;
mod nav;
mod notifications;
mod shortcuts;
mod updates;

use tauri::{webview::Color, App, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

/// Etichetta dell'unica finestra dell'app.
pub const MAIN_LABEL: &str = "main";

/// Porta in primo piano la finestra principale, se esiste.
fn focus_main<R: tauri::Runtime>(app: &tauri::AppHandle<R>) {
    if let Some(window) = app.get_webview_window(MAIN_LABEL) {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

/// Crea la finestra principale. I task successivi aggiungono qui handler e script.
fn build_main_window(app: &App) -> tauri::Result<WebviewWindow> {
    // Si parte dalla pagina locale, che controlla la connessione e poi naviga su endstep.cc.
    let url = WebviewUrl::App("index.html".into());
    let builder = WebviewWindowBuilder::new(app, MAIN_LABEL, url);
    let builder = nav::attach(builder, app.handle().clone());
    downloads::attach(builder)
        .title("Endstep")
        .inner_size(1440.0, 900.0)
        .min_inner_size(1024.0, 640.0)
        .background_color(Color(0x0a, 0x08, 0x06, 0xff))
        .zoom_hotkeys_enabled(true)
        .initialization_script(include_str!("../scripts/notification-shim.js"))
        .initialization_script(include_str!("../scripts/shortcuts.js"))
        .build()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        // Deve essere il primo plugin registrato.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            focus_main(app);
        }))
        .plugin(tauri_plugin_window_state::Builder::default().build())
        .plugin(tauri_plugin_opener::init())
        .plugin(notifications::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_process::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            notifications::show_notification,
            shortcuts::toggle_fullscreen
        ])
        .setup(|app| {
            #[cfg(target_os = "macos")]
            {
                app.manage(shortcuts::Zoom::default());
                app.set_menu(shortcuts::build_menu(app.handle())?)?;
                app.on_menu_event(|app, event| {
                    if event.id().as_ref() == shortcuts::CHECK_UPDATES_ID {
                        tauri::async_runtime::spawn(updates::check_for_updates(app.clone(), true));
                    } else {
                        shortcuts::handle_menu_event(app, event);
                    }
                });
            }
            build_main_window(app)?;
            tauri::async_runtime::spawn(updates::check_for_updates(app.handle().clone(), false));
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("errore durante l'avvio di Endstep");
}
