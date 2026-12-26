//! Filtro di navigazione: decide quali URL restano nella finestra e quali vanno al browser di sistema.

use tauri::{webview::NewWindowResponse, AppHandle, Manager, Runtime, WebviewWindowBuilder};
use tauri_plugin_opener::OpenerExt;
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

/// Apre un URL nel browser di sistema; gli errori vengono solo registrati.
fn open_external<R: Runtime>(app: &AppHandle<R>, url: &Url) {
    if let Err(err) = app.opener().open_url(url.as_str(), None::<&str>) {
        eprintln!("impossibile aprire {url} nel browser: {err}");
    }
}

/// Collega il filtro di navigazione alla finestra principale.
pub fn attach<'a, R: Runtime, M: Manager<R>>(
    builder: WebviewWindowBuilder<'a, R, M>,
    app: AppHandle<R>,
) -> WebviewWindowBuilder<'a, R, M> {
    let nav_app = app.clone();
    builder
        .on_navigation(move |url| match classify(url) {
            NavDecision::InApp => true,
            NavDecision::External => {
                open_external(&nav_app, url);
                false
            }
            NavDecision::Ignore => false,
        })
        .on_new_window(move |url, _features| {
            match classify(&url) {
                NavDecision::InApp => {
                    // I target=_blank interni restano nella finestra principale.
                    // La navigazione è rimandata per non agire dentro la callback della webview.
                    let app = app.clone();
                    tauri::async_runtime::spawn(async move {
                        if let Some(window) = app.get_webview_window(crate::MAIN_LABEL) {
                            let _ = window.navigate(url);
                        }
                    });
                }
                NavDecision::External => open_external(&app, &url),
                NavDecision::Ignore => {}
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
}
