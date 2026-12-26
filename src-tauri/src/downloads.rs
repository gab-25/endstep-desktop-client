//! Download avviati dalla pagina: salvati nella cartella Download con notifica a fine download.

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use tauri::{webview::DownloadEvent, Manager, Runtime, WebviewWindowBuilder};
use url::Url;

use crate::notifications::notify_simple;

/// Percorso in cui salvare un download dentro `dir`, senza uscire dalla cartella
/// e senza sovrascrivere file esistenti.
pub fn download_target(dir: &Path, suggested: Option<&str>, url: &Url) -> PathBuf {
    let name = suggested
        .and_then(clean_name)
        .or_else(|| url_name(url).as_deref().and_then(clean_name))
        .unwrap_or_else(|| DEFAULT_NAME.to_owned());
    dedup(dir, &name)
}

const DEFAULT_NAME: &str = "download";

/// Ultimo segmento del path di un URL http(s). Per `blob:` e `data:` non c'è un nome utile.
fn url_name(url: &Url) -> Option<String> {
    if !matches!(url.scheme(), "http" | "https") {
        return None;
    }
    url.path_segments()?.rev().find(|s| !s.is_empty()).map(str::to_owned)
}

/// Tiene solo il componente finale e sostituisce i caratteri non validi sui filesystem comuni.
fn clean_name(raw: &str) -> Option<String> {
    let last = raw.rsplit(['/', '\\']).next().unwrap_or(raw);
    let replaced: String = last
        .chars()
        .map(|c| if matches!(c, ':' | '*' | '?' | '"' | '<' | '>' | '|') || c.is_control() { '_' } else { c })
        .collect();
    let trimmed = replaced.trim_matches(|c: char| c == '.' || c.is_whitespace());
    (!trimmed.is_empty()).then(|| trimmed.to_owned())
}

/// `name`, oppure `stem (n).ext` con il primo n libero.
fn dedup(dir: &Path, name: &str) -> PathBuf {
    let candidate = dir.join(name);
    if !candidate.exists() {
        return candidate;
    }
    let path = Path::new(name);
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or(DEFAULT_NAME);
    let ext = path.extension().and_then(|e| e.to_str());
    (1..)
        .map(|n| match ext {
            Some(ext) => dir.join(format!("{stem} ({n}).{ext}")),
            None => dir.join(format!("{stem} ({n})")),
        })
        .find(|p| !p.exists())
        .expect("esiste sempre un nome libero")
}

/// Collega la gestione dei download alla finestra principale.
pub fn attach<'a, R: Runtime, M: Manager<R>>(builder: WebviewWindowBuilder<'a, R, M>) -> WebviewWindowBuilder<'a, R, M> {
    // Destinazioni per URL: su macOS l'evento Finished non riporta il percorso.
    let destinations: Arc<Mutex<HashMap<String, PathBuf>>> = Arc::default();
    builder.on_download(move |webview, event| {
        let app = webview.app_handle();
        match event {
            DownloadEvent::Requested { url, destination } => {
                let dir = app.path().download_dir().or_else(|_| app.path().home_dir());
                let Ok(dir) = dir else { return false };
                // La webview precompila la destinazione con il nome suggerito dalla pagina.
                let suggested = destination.file_name().and_then(|n| n.to_str()).map(str::to_owned);
                *destination = download_target(&dir, suggested.as_deref(), &url);
                destinations.lock().unwrap().insert(url.to_string(), destination.clone());
                true
            }
            DownloadEvent::Finished { url, path, success } => {
                let saved = destinations.lock().unwrap().remove(url.as_str());
                let path = path.or(saved);
                if success {
                    let name = path
                        .as_deref()
                        .and_then(Path::file_name)
                        .map(|n| n.to_string_lossy().into_owned())
                        .unwrap_or_default();
                    notify_simple(app, "Download complete", &name);
                } else {
                    notify_simple(app, "Download failed", url.as_str());
                }
                true
            }
            _ => true,
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn u(s: &str) -> Url {
        Url::parse(s).unwrap()
    }

    /// Directory temporanea vuota e unica per test.
    fn temp_dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("endstep-dl-test-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn uses_suggested_name() {
        let d = temp_dir("suggested");
        assert_eq!(download_target(&d, Some("deck.csv"), &u("https://endstep.cc/x")), d.join("deck.csv"));
    }

    #[test]
    fn falls_back_to_url_segment_then_default() {
        let d = temp_dir("fallback");
        assert_eq!(download_target(&d, None, &u("https://endstep.cc/r/game.esreplay")), d.join("game.esreplay"));
        assert_eq!(download_target(&d, None, &u("blob:https://endstep.cc/0f0e")), d.join("download"));
        assert_eq!(download_target(&d, None, &u("https://endstep.cc/")), d.join("download"));
    }

    #[test]
    fn download_target_sanitizes_and_dedups() {
        let d = temp_dir("sanitize");
        let x = u("https://endstep.cc/x");
        assert_eq!(download_target(&d, Some("../../etc/passwd"), &x), d.join("passwd"));
        assert_eq!(download_target(&d, Some("a:b?.csv"), &x), d.join("a_b_.csv"));
        assert_eq!(download_target(&d, Some(" .. "), &u("blob:https://endstep.cc/1")), d.join("download"));
        std::fs::write(d.join("deck.csv"), "").unwrap();
        assert_eq!(download_target(&d, Some("deck.csv"), &x), d.join("deck (1).csv"));
        std::fs::write(d.join("deck (1).csv"), "").unwrap();
        assert_eq!(download_target(&d, Some("deck.csv"), &x), d.join("deck (2).csv"));
    }
}
