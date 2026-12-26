//! Aggiornamenti automatici tramite GitHub Releases.

use std::ffi::OsStr;
use tauri::{AppHandle, Runtime};
use tauri_plugin_dialog::{DialogExt, MessageDialogButtons, MessageDialogKind};
use tauri_plugin_opener::OpenerExt;
use tauri_plugin_updater::UpdaterExt;

const RELEASES_URL: &str = "https://github.com/gab-25/endstep-desktop-client/releases/latest";

#[derive(Debug, PartialEq, Eq)]
pub enum InstallKind {
    /// AppImage, Windows e macOS: l'updater sostituisce l'app da solo.
    SelfUpdating,
    /// Pacchetto .deb/.rpm: l'utente scarica la nuova versione a mano.
    LinuxPackage,
}

pub fn install_kind(os: &str, appimage_env: Option<&OsStr>) -> InstallKind {
    if os == "linux" && appimage_env.is_none() {
        InstallKind::LinuxPackage
    } else {
        InstallKind::SelfUpdating
    }
}

/// Tipo di installazione dell'app in esecuzione.
fn current_install_kind() -> InstallKind {
    install_kind(std::env::consts::OS, std::env::var_os("APPIMAGE").as_deref())
}

/// Mostra un messaggio e restituisce true se l'utente sceglie `ok` (senza bloccare il runtime async).
async fn ask<R: Runtime>(app: &AppHandle<R>, message: String, buttons: MessageDialogButtons) -> bool {
    let dialog = app
        .dialog()
        .message(message)
        .title("Endstep")
        .kind(MessageDialogKind::Info)
        .buttons(buttons);
    tauri::async_runtime::spawn_blocking(move || dialog.blocking_show())
        .await
        .unwrap_or(false)
}

/// Controlla se c'è una nuova versione. Con `interactive` (voce di menu) segnala anche
/// "nessun aggiornamento" ed errori; all'avvio gli errori vengono solo registrati.
pub async fn check_for_updates<R: Runtime>(app: AppHandle<R>, interactive: bool) {
    let result = match app.updater() {
        Ok(updater) => updater.check().await,
        Err(err) => Err(err),
    };
    let update = match result {
        Ok(Some(update)) => update,
        Ok(None) => {
            if interactive {
                ask(&app, "You're up to date.".into(), MessageDialogButtons::Ok).await;
            }
            return;
        }
        Err(err) => {
            eprintln!("controllo aggiornamenti fallito: {err}");
            if interactive {
                ask(&app, "Couldn't check for updates.".into(), MessageDialogButtons::Ok).await;
            }
            return;
        }
    };

    match current_install_kind() {
        InstallKind::SelfUpdating => {
            let message = format!("Endstep {} is available. Install and restart?", update.version);
            let buttons = MessageDialogButtons::OkCancelCustom("Install".into(), "Later".into());
            if !ask(&app, message, buttons).await {
                return;
            }
            match update.download_and_install(|_, _| {}, || {}).await {
                Ok(()) => app.restart(),
                Err(err) => {
                    eprintln!("installazione aggiornamento fallita: {err}");
                    ask(&app, "The update couldn't be installed.".into(), MessageDialogButtons::Ok).await;
                }
            }
        }
        InstallKind::LinuxPackage => {
            let message = format!(
                "Endstep {} is available. Download it from the releases page?",
                update.version
            );
            let buttons = MessageDialogButtons::OkCancelCustom("Open releases".into(), "Later".into());
            if ask(&app, message, buttons).await {
                let _ = app.opener().open_url(RELEASES_URL, None::<&str>);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn linux_without_appimage_is_a_package_install() {
        assert_eq!(install_kind("linux", None), InstallKind::LinuxPackage);
    }

    #[test]
    fn appimage_self_updates() {
        assert_eq!(
            install_kind("linux", Some(OsStr::new("/home/u/Endstep.AppImage"))),
            InstallKind::SelfUpdating
        );
    }

    #[test]
    fn windows_and_macos_self_update() {
        assert_eq!(install_kind("windows", None), InstallKind::SelfUpdating);
        assert_eq!(install_kind("macos", None), InstallKind::SelfUpdating);
    }
}
