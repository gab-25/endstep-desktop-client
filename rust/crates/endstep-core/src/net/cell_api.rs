//! Instradamento delle rotte `/lobbies…` (e `/matches/`, `/queue`, …) verso la cell, come il sito
//! e `cell_api.gd`:
//! - senza una cell nota la chiamata va a `<cell_origin>/api<path>` con il bearer della cell del
//!   socket principale (senza cookie);
//! - se la chiave di instradamento è legata a una cell, la chiamata va lì con un bearer di quella
//!   cell (`POST /api/cells/token {cell}`, con i cookie, tenuto finché mancano più di 5 s alla
//!   scadenza, al massimo 5 minuti);
//! - su 421 `CELL_MISDIRECTED {cell}` si lega la chiave e si riprova una volta;
//! - dopo un `POST /lobbies` riuscito su una cell nota, l'id del tavolo nuovo si lega a quella cell;
//! - un 401 della cell cancella il suo bearer, senza nuovi tentativi;
//! - un `POST /lobbies` rifiutato con 421 verso `c1` si ripete una volta sul gateway con il cookie;
//! - `reset` fa crescere una generazione: token e risposte arrivati dopo si scartano.
//!
//! Bearer e codici d'invito non finiscono mai nei log.

use super::api_client::{ApiOutcome, Body};
use super::client::Client;
use super::cookie_jar::parse_url;
use super::http::Method;
use crate::{log, redact};
use indexmap::IndexMap;
use regex::Regex;
use serde_json::{Value, json};
use std::sync::{Arc, LazyLock, Mutex};

pub const CELL_RE: &str = "^c[0-9]{1,3}$";
pub const BEARER_RE: &str = "^[A-Za-z0-9_.-]+$";
pub const MAX_TTL_MS: i64 = 300_000;
pub const RENEW_MARGIN_MS: i64 = 5000;
pub const MAX_ROUTES: usize = 64;
pub const MAX_CREDS: usize = 8;
pub const QUEUE_ROUTE: &str = "queue:self";
pub const ROUTE_PREFIXES: [(&str, &str); 4] =
    [("/matches/", "match"), ("/lobbies/", "lobby"), ("/drafts/", "draft"), ("/tournaments/", "tournament")];

static CELL: LazyLock<Regex> = LazyLock::new(|| Regex::new(CELL_RE).unwrap());
static BEARER: LazyLock<Regex> = LazyLock::new(|| Regex::new(BEARER_RE).unwrap());

/// Credenziali della cell del socket principale (`cell_origin`, `cell_bearer`), lette dal
/// socket sul thread principale quando la richiesta parte.
#[derive(Debug, Clone, Default)]
pub struct SocketCreds {
    pub origin: String,
    pub bearer: String,
}

#[derive(Debug, Clone)]
struct Cred {
    origin: String,
    bearer: String,
    expires_at: i64,
}

#[derive(Default)]
struct State {
    creds: IndexMap<String, Cred>,
    routes: IndexMap<String, String>,
    generation: u64,
}

pub struct CellApi {
    client: Mutex<Arc<Client>>,
    state: Mutex<State>,
    trusted_test_origin: Mutex<String>,
}

/// Chiave di instradamento ricavata dal path; "" se il path non ne ha.
pub fn route_key_for(path: &str) -> String {
    if path == "/queue" || path.starts_with("/queue/") {
        return QUEUE_ROUTE.into();
    }
    for (prefix, kind) in ROUTE_PREFIXES {
        if let Some(rest) = path.strip_prefix(prefix) {
            let cut = rest.find(['/', '?', '#']).unwrap_or(rest.len());
            let id = &rest[..cut];
            return if id.is_empty() { String::new() } else { format!("{kind}:{id}") };
        }
    }
    String::new()
}

/// `https://<cell>.<host>`, senza porta, credenziali, path né slash finale.
pub fn valid_origin(cell: &str, origin: &str, host: &str) -> bool {
    CELL.is_match(cell) && !host.is_empty() && origin == format!("https://{cell}.{host}")
}

fn misdirected_cell(r: &ApiOutcome) -> Option<String> {
    if r.status != 421 {
        return None;
    }
    let code = r.data.get("code").map(crate::protocol::values::to_str).unwrap_or_default();
    (code == "CELL_MISDIRECTED").then(|| r.data.get("cell").map(crate::protocol::values::to_str).unwrap_or_default())
}

fn is_int(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_i64().or_else(|| {
            n.as_f64().filter(|f| *f == f.floor() && f.abs() < crate::json::MAX_SAFE).map(|f| f as i64)
        }),
        _ => None,
    }
}

fn api_url(origin: &str, path: &str) -> String {
    format!("{}/api{path}", origin.trim_end_matches('/'))
}

fn cell_auth() -> ApiOutcome {
    ApiOutcome { error: "cell_auth".into(), ..Default::default() }
}

impl CellApi {
    pub fn new(client: Arc<Client>) -> Arc<CellApi> {
        Arc::new(CellApi { client: Mutex::new(client), state: Mutex::default(), trusted_test_origin: Mutex::default() })
    }

    fn st(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn client(&self) -> Arc<Client> {
        self.client.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// Solo test: se non vuota, l'origine del token deve essere esattamente questa.
    pub fn set_trusted_test_origin(&self, v: &str) {
        *self.trusted_test_origin.lock().unwrap_or_else(|e| e.into_inner()) = v.into();
    }

    pub fn trusted_test_origin(&self) -> String {
        self.trusted_test_origin.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// Nuovo socket principale (nuovo accesso o uscita): rotte e bearer si dimenticano.
    pub fn reset(&self, client: Option<Arc<Client>>) {
        let mut st = self.st();
        st.generation += 1;
        st.creds.clear();
        st.routes.clear();
        if let Some(c) = client {
            *self.client.lock().unwrap_or_else(|e| e.into_inner()) = c;
        }
    }

    pub fn has_credentials(&self, cell: &str) -> bool {
        self.st().creds.contains_key(cell)
    }

    /// Lega `route_key` a `cell` (le rotte più vecchie escono oltre `MAX_ROUTES`).
    pub fn bind(&self, route_key: &str, cell: &str) {
        if route_key.is_empty() || !CELL.is_match(cell) {
            return;
        }
        let mut st = self.st();
        st.routes.shift_remove(route_key);
        st.routes.insert(route_key.into(), cell.into());
        while st.routes.len() > MAX_ROUTES {
            st.routes.shift_remove_index(0);
        }
    }

    pub fn cell_for(&self, route_key: &str) -> String {
        self.st().routes.get(route_key).cloned().unwrap_or_default()
    }

    fn generation(&self) -> u64 {
        self.st().generation
    }

    /// `path` senza `/api`, per esempio `"/lobbies/abc"`. `route_key` vuota: ricavata dal path.
    pub async fn request(&self, method: Method, path: &str, body: Body, route_key: &str, sock: &SocketCreds) -> ApiOutcome {
        let route_key = if route_key.is_empty() { route_key_for(path) } else { route_key.to_string() };
        let creating = path == "/lobbies" && method == Method::Post;
        let cell = if route_key.is_empty() { String::new() } else { self.cell_for(&route_key) };
        let generation = self.generation();
        let client = self.client();
        let r = if !cell.is_empty() {
            self.to_cell(&cell, method, path, body.clone()).await
        } else {
            client.request(method, &api_url(&sock.origin, path), body.clone(), &sock.bearer).await
        };
        if generation != self.generation() {
            return r;
        }
        let Some(target) = misdirected_cell(&r) else {
            if creating && !cell.is_empty() {
                self.bind_created(&cell, &r);
            }
            return r;
        };
        log::info("CellApi: 421 CELL_MISDIRECTED", Some(&json!({"path": redact::url(path), "cell": target})));
        if creating && target == "c1" {
            return client.request(method, &format!("/api{path}"), body, "").await;
        }
        if !CELL.is_match(&target) {
            return r;
        }
        if !route_key.is_empty() {
            self.bind(&route_key, &target);
        }
        let again = self.to_cell(&target, method, path, body).await;
        if again.error == "cell_auth" {
            return r;
        }
        if generation != self.generation() {
            return again;
        }
        if creating {
            self.bind_created(&target, &again);
        }
        again
    }

    async fn to_cell(&self, cell: &str, method: Method, path: &str, body: Body) -> ApiOutcome {
        let Some(c) = self.credentials(cell).await else { return cell_auth() };
        let r = self.client().request(method, &api_url(&c.origin, path), body, &c.bearer).await;
        if r.status == 401 {
            log::warn("CellApi: 401 dalla cell, bearer dimenticato", Some(&json!({"cell": cell})));
            self.st().creds.shift_remove(cell);
        }
        r
    }

    async fn credentials(&self, cell: &str) -> Option<Cred> {
        let client = self.client();
        let now_ms = || (client.clock().unix_secs() * 1000.0) as i64;
        {
            let mut st = self.st();
            if let Some(c) = st.creds.get(cell)
                && now_ms() + RENEW_MARGIN_MS < c.expires_at
            {
                return Some(c.clone());
            }
            st.creds.shift_remove(cell);
        }
        let generation = self.generation();
        let t = client.request(Method::Post, "/api/cells/token", Body::Json(json!({"cell": cell})), "").await;
        if generation != self.generation() {
            log::warn("CellApi: sessione cambiata durante il token, scartato", Some(&json!({"cell": cell})));
            return None;
        }
        let c = if t.ok { self.accept_token(cell, &t.data, now_ms(), &client.base_url()) } else { None };
        let Some(c) = c else {
            log::warn("CellApi: token per la cell non ottenuto", Some(&json!({"cell": cell, "status": t.status})));
            return None;
        };
        let mut st = self.st();
        st.creds.insert(cell.into(), c.clone());
        while st.creds.len() > MAX_CREDS {
            st.creds.shift_remove_index(0);
        }
        Some(c)
    }

    fn accept_token(&self, cell: &str, data: &Value, now: i64, base_url: &str) -> Option<Cred> {
        if data.get("cell").map(crate::protocol::values::to_str).as_deref() != Some(cell) {
            return None;
        }
        let origin = data.get("origin")?.as_str()?;
        let bearer = data.get("bearer")?.as_str()?;
        let trusted = self.trusted_test_origin();
        if !trusted.is_empty() {
            if origin != trusted {
                return None;
            }
        } else if !valid_origin(cell, origin, &parse_url(base_url).host) {
            return None;
        }
        if bearer.is_empty() || bearer.len() > 8192 || !BEARER.is_match(bearer) {
            return None;
        }
        let exp = is_int(data.get("expiresAt"))?;
        let session_exp = is_int(data.get("sessionExpiresAt"))?;
        if exp <= now || exp > session_exp {
            return None;
        }
        Some(Cred { origin: origin.into(), bearer: bearer.into(), expires_at: exp.min(now + MAX_TTL_MS) })
    }

    fn bind_created(&self, cell: &str, r: &ApiOutcome) {
        if r.ok
            && let Some(Value::String(id)) = r.data.get("id")
            && !id.is_empty()
        {
            self.bind(&format!("lobby:{id}"), cell);
        }
    }
}

/// La coda (`/api/queue`): sul gateway con il cookie; con `queue:self` legata a una cell, sulla
/// cell. Su 421 `CELL_MISDIRECTED` si lega la chiave e si ripete una volta sulla cell. Unico
/// punto per POST, DELETE e GET della coda. `cells` assente: solo il gateway.
pub async fn queue_request(client: &Client, cells: Option<&CellApi>, method: Method, body: Body, sock: &SocketCreds) -> ApiOutcome {
    if let Some(c) = cells
        && !c.cell_for(QUEUE_ROUTE).is_empty()
    {
        return c.request(method, "/queue", body, QUEUE_ROUTE, sock).await;
    }
    let r = client.request(method, "/api/queue", body.clone(), "").await;
    let (Some(cells), Some(cell)) = (cells, misdirected_cell(&r)) else { return r };
    cells.bind(QUEUE_ROUTE, &cell);
    if cells.cell_for(QUEUE_ROUTE) != cell {
        return r;
    }
    log::info("CellApi: 421 CELL_MISDIRECTED sulla coda", Some(&json!({"cell": cell})));
    cells.request(method, "/queue", body, QUEUE_ROUTE, sock).await
}
