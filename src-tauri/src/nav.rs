//! Filtro di navigazione: decide quali URL restano nella finestra e quali vanno al browser di sistema.

use tauri::{webview::NewWindowResponse, AppHandle, Manager, Runtime, WebviewWindowBuilder};
use tauri_plugin_opener::OpenerExt;
use std::sync::{Arc, Mutex};
use url::Url;

#[derive(Debug, PartialEq, Eq)]
pub enum NavDecision {
    /// La navigazione resta nella finestra dell'app.
    InApp,
    /// L'URL va aperto nel browser di sistema.
    External,
    /// La navigazione viene bloccata e basta.
    Ignore,
}

/// Host locali con cui Tauri serve le pagine dell'app (varia per piattaforma).
const LOCAL_HOSTS: [(&str, &str); 3] = [
    ("tauri", "localhost"),
    ("http", "tauri.localhost"),
    ("https", "tauri.localhost"),
];

fn is_endstep_host(host: &str) -> bool {
    host == "endstep.cc" || host.ends_with(".endstep.cc")
}

/// Host attraversati dal login con Discord. Tutto `discord.com` resta in app perché su
/// Linux e macOS l'handler riceve anche le navigazioni degli iframe (verifiche Cloudflare
/// e hCaptcha della pagina di login) senza poterle distinguere dalla pagina principale.
/// Gli inviti (`discord.gg`) restano esterni.
fn is_discord_login_host(host: &str) -> bool {
    host == "discord.com"
        || host == "hcaptcha.com"
        || host.ends_with(".hcaptcha.com")
        || host == "challenges.cloudflare.com"
}

pub fn classify(url: &Url) -> NavDecision {
    let scheme = url.scheme();
    let host = url.host_str().unwrap_or("").to_ascii_lowercase();

    if LOCAL_HOSTS.iter().any(|(s, h)| *s == scheme && *h == host) {
        return NavDecision::InApp;
    }

    match scheme {
        "blob" | "data" | "about" => NavDecision::InApp,
        "https" if is_endstep_host(&host) => NavDecision::InApp,
        "https" if is_discord_login_host(&host) => NavDecision::InApp,
        "http" | "https" | "mailto" => NavDecision::External,
        _ => NavDecision::Ignore,
    }
}

/// true se `url` appartiene al server di sviluppo della CLI di Tauri (`tauri dev` serve la
/// pagina locale da `devUrl`, es. `http://127.0.0.1:1430/`). `dev_origin` è `None` nelle build release.
pub fn is_dev_origin(url: &Url, dev_origin: Option<&Url>) -> bool {
    dev_origin.is_some_and(|dev| url.origin() == dev.origin())
}

/// Cosa fare con una richiesta di nuova finestra (`target=_blank`, `window.open`).
#[derive(Debug, PartialEq, Eq)]
pub enum NewWindowAction {
    /// Carica l'URL nella finestra principale.
    NavigateMain,
    /// Apri l'URL nel browser di sistema.
    OpenExternal,
    /// Ignora la richiesta.
    Ignore,
}

pub fn new_window_action(url: &Url) -> NewWindowAction {
    match classify(url) {
        // Una nuova finestra vuota, blob o data sostituirebbe il gioco con una pagina senza via d'uscita.
        NavDecision::InApp if matches!(url.scheme(), "about" | "blob" | "data") => NewWindowAction::Ignore,
        NavDecision::InApp => NewWindowAction::NavigateMain,
        NavDecision::External => NewWindowAction::OpenExternal,
        NavDecision::Ignore => NewWindowAction::Ignore,
    }
}

/// Limita le aperture automatiche nel browser di sistema: su Linux e macOS anche gli
/// iframe passano dall'handler di navigazione, e un iframe in loop aprirebbe schede all'infinito.
pub struct ExternalOpenGate {
    last: Option<std::time::Instant>,
}

impl ExternalOpenGate {
    pub const MIN_INTERVAL: std::time::Duration = std::time::Duration::from_secs(2);

    pub fn new() -> Self {
        Self { last: None }
    }

    /// true se un'apertura all'istante `now` è permessa (e la registra).
    pub fn allow(&mut self, now: std::time::Instant) -> bool {
        if self.last.is_some_and(|last| now.duration_since(last) < Self::MIN_INTERVAL) {
            return false;
        }
        self.last = Some(now);
        true
    }
}

/// Apre un URL nel browser di sistema, al massimo una volta ogni `MIN_INTERVAL`.
fn open_external<R: Runtime>(app: &AppHandle<R>, gate: &Mutex<ExternalOpenGate>, url: &Url) {
    if !gate.lock().unwrap().allow(std::time::Instant::now()) {
        eprintln!("apertura esterna di {url} ignorata (troppo ravvicinata)");
        return;
    }
    if let Err(err) = app.opener().open_url(url.as_str(), None::<&str>) {
        eprintln!("impossibile aprire {url} nel browser: {err}");
    }
}

/// Collega il filtro di navigazione alla finestra principale.
pub fn attach<'a, R: Runtime, M: Manager<R>>(
    builder: WebviewWindowBuilder<'a, R, M>,
    app: AppHandle<R>,
) -> WebviewWindowBuilder<'a, R, M> {
    let gate = Arc::new(Mutex::new(ExternalOpenGate::new()));
    let (nav_app, nav_gate) = (app.clone(), gate.clone());
    // Solo in sviluppo: con `tauri dev` la pagina locale arriva dal server della CLI.
    let dev_origin = if tauri::is_dev() { app.config().build.dev_url.clone() } else { None };
    builder
        .on_navigation(move |url| match classify(url) {
            _ if is_dev_origin(url, dev_origin.as_ref()) => true,
            NavDecision::InApp => true,
            NavDecision::External => {
                open_external(&nav_app, &nav_gate, url);
                false
            }
            NavDecision::Ignore => false,
        })
        .on_new_window(move |url, _features| {
            match new_window_action(&url) {
                NewWindowAction::NavigateMain => {
                    // I target=_blank interni restano nella finestra principale.
                    // La navigazione è rimandata per non agire dentro la callback della webview.
                    let app = app.clone();
                    tauri::async_runtime::spawn(async move {
                        if let Some(window) = app.get_webview_window(crate::MAIN_LABEL) {
                            let _ = window.navigate(url);
                        }
                    });
                }
                NewWindowAction::OpenExternal => open_external(&app, &gate, &url),
                NewWindowAction::Ignore => {}
            }
            NewWindowResponse::Deny
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(s: &str) -> NavDecision {
        classify(&Url::parse(s).unwrap())
    }

    #[test]
    fn endstep_origins_stay_in_app() {
        assert_eq!(c("https://endstep.cc/"), NavDecision::InApp);
        assert_eq!(c("https://endstep.cc/decks?x=1"), NavDecision::InApp);
        assert_eq!(c("https://api.endstep.cc/auth/discord/callback?code=1"), NavDecision::InApp);
    }

    #[test]
    fn discord_login_chain_stays_in_app() {
        assert_eq!(c("https://discord.com/oauth2/authorize?client_id=1&state=x"), NavDecision::InApp);
        assert_eq!(
            c("https://discord.com/login?redirect_to=%2Foauth2%2Fauthorize%3Fclient_id%3D1"),
            NavDecision::InApp
        );
        assert_eq!(c("https://discord.com/api/oauth2/authorize?client_id=1"), NavDecision::InApp);
    }

    #[test]
    fn discord_invites_are_external() {
        assert_eq!(c("https://discord.gg/RfbeSw8bEw"), NavDecision::External);
    }

    #[test]
    fn discord_login_subframes_stay_in_app() {
        // Su Linux e macOS l'handler vede anche le navigazioni degli iframe.
        assert_eq!(c("https://discord.com/cdn-cgi/challenge-platform/h/b/turnstile"), NavDecision::InApp);
        assert_eq!(c("https://newassets.hcaptcha.com/captcha/v1/abc/static/hcaptcha.html"), NavDecision::InApp);
        assert_eq!(c("https://hcaptcha.com/checksiteconfig"), NavDecision::InApp);
        assert_eq!(c("https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/g/turnstile/if/ov2"), NavDecision::InApp);
        assert_eq!(c("https://evilhcaptcha.com/"), NavDecision::External);
    }

    #[test]
    fn lookalike_hosts_are_external() {
        assert_eq!(c("https://endstep.cc.evil.com/"), NavDecision::External);
        assert_eq!(c("https://evilendstep.cc/"), NavDecision::External);
        assert_eq!(c("http://endstep.cc/"), NavDecision::External);
        assert_eq!(c("http://discord.com/oauth2/authorize"), NavDecision::External);
    }

    #[test]
    fn local_and_inline_schemes_stay_in_app() {
        assert_eq!(c("tauri://localhost/index.html"), NavDecision::InApp);
        assert_eq!(c("http://tauri.localhost/index.html"), NavDecision::InApp);
        assert_eq!(c("blob:https://endstep.cc/0f0e-11"), NavDecision::InApp);
        assert_eq!(c("about:blank"), NavDecision::InApp);
    }

    #[test]
    fn third_party_sites_and_mail_are_external() {
        assert_eq!(c("https://www.patreon.com/c/endstep/membership"), NavDecision::External);
        assert_eq!(c("mailto:contact@endstep.cc"), NavDecision::External);
    }

    #[test]
    fn dangerous_schemes_are_ignored() {
        assert_eq!(c("javascript:alert(1)"), NavDecision::Ignore);
        assert_eq!(c("file:///etc/passwd"), NavDecision::Ignore);
    }

    #[test]
    fn blank_blob_and_data_new_windows_are_ignored() {
        let w = |s: &str| new_window_action(&Url::parse(s).unwrap());
        assert_eq!(w("about:blank"), NewWindowAction::Ignore);
        assert_eq!(w("blob:https://endstep.cc/0f0e"), NewWindowAction::Ignore);
        assert_eq!(w("data:text/plain,hi"), NewWindowAction::Ignore);
        assert_eq!(w("javascript:alert(1)"), NewWindowAction::Ignore);
    }

    #[test]
    fn endstep_new_windows_load_in_main_and_others_go_external() {
        let w = |s: &str| new_window_action(&Url::parse(s).unwrap());
        assert_eq!(w("https://endstep.cc/decks"), NewWindowAction::NavigateMain);
        assert_eq!(w("https://discord.com/oauth2/authorize?x=1"), NewWindowAction::NavigateMain);
        assert_eq!(w("https://www.patreon.com/c/endstep"), NewWindowAction::OpenExternal);
        assert_eq!(w("mailto:contact@endstep.cc"), NewWindowAction::OpenExternal);
    }

    #[test]
    fn external_opens_are_rate_limited() {
        use std::time::{Duration, Instant};
        let mut gate = ExternalOpenGate::new();
        let t0 = Instant::now();
        assert!(gate.allow(t0));
        assert!(!gate.allow(t0 + Duration::from_millis(500)));
        assert!(!gate.allow(t0 + Duration::from_millis(1900)));
        assert!(gate.allow(t0 + ExternalOpenGate::MIN_INTERVAL));
    }

    #[test]
    fn dev_server_origin_is_local_only_in_dev() {
        let dev = Url::parse("http://127.0.0.1:1430/").unwrap();
        let u = |s: &str| Url::parse(s).unwrap();
        assert!(is_dev_origin(&u("http://127.0.0.1:1430/"), Some(&dev)));
        assert!(is_dev_origin(&u("http://127.0.0.1:1430/index.html?x=1"), Some(&dev)));
        assert!(!is_dev_origin(&u("http://127.0.0.1:1431/"), Some(&dev)));
        assert!(!is_dev_origin(&u("http://localhost:1430/"), Some(&dev)));
        assert!(!is_dev_origin(&u("https://127.0.0.1:1430/"), Some(&dev)));
        assert!(!is_dev_origin(&u("http://127.0.0.1:1430/"), None));
    }
}
