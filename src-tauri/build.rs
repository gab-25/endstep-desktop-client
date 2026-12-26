fn main() {
    // Comandi dell'app esposti alla pagina remota tramite la capability `remote`.
    tauri_build::try_build(
        tauri_build::Attributes::new().app_manifest(
            tauri_build::AppManifest::new().commands(&["show_notification", "toggle_fullscreen"]),
        ),
    )
    .expect("tauri build");
}
