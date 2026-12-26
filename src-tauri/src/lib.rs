mod nav;

use tauri::{webview::Color, App, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

/// Etichetta dell'unica finestra dell'app.
pub const MAIN_LABEL: &str = "main";
/// Origine di gioco.
pub const START_URL: &str = "https://endstep.cc/";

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
    let url = WebviewUrl::External(START_URL.parse().expect("START_URL valido"));
    let builder = WebviewWindowBuilder::new(app, MAIN_LABEL, url);
    nav::attach(builder, app.handle().clone())
        .title("Endstep")
        .inner_size(1440.0, 900.0)
        .min_inner_size(1024.0, 640.0)
        .background_color(Color(0x0a, 0x08, 0x06, 0xff))
        .zoom_hotkeys_enabled(true)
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
        .setup(|app| {
            build_main_window(app)?;
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("errore durante l'avvio di Endstep");
}
