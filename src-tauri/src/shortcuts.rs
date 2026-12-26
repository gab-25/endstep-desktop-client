//! Scorciatoie da tastiera e menu macOS (completato nel Task 6).

use tauri::{Runtime, WebviewWindow};

/// Attiva o disattiva lo schermo intero della finestra (stub, implementato nel Task 6).
#[tauri::command]
pub fn toggle_fullscreen<R: Runtime>(_window: WebviewWindow<R>) -> Result<(), String> {
    Ok(())
}
