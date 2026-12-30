//! Richieste REST di Endstep, come `api_client.gd`. Con `bearer` manda `Authorization: Bearer`
//! e nessun cookie, come il sito. La risposta è JSON solo se `content-type` contiene `json`.
//! I cookie restano fuori da qui: il chiamante passa l'intestazione `Cookie` e riceve le righe
//! `Set-Cookie` da salvare.

use super::http::{HttpRequest, Method, Transport};
use crate::{json, log, redact};
use serde_json::{Value, json};
use std::time::Duration;

pub const TIMEOUT: Duration = Duration::from_secs(30);

#[derive(Debug, Clone, PartialEq)]
pub enum Body {
    None,
    /// Una stringa si manda così com'è.
    Text(String),
    Json(Value),
}

#[derive(Debug, Clone)]
pub struct ApiRequest {
    pub method: Method,
    pub path: String,
    pub body: Body,
    pub bearer: String,
    /// Valore dell'intestazione `Cookie` (ignorato con `bearer`).
    pub cookie_header: String,
}

/// Esito di una richiesta, come `ApiResult`. `error`: "" | "network" | "http" | "bad_json".
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ApiOutcome {
    pub ok: bool,
    pub status: i64,
    pub data: Value,
    pub error: String,
    pub raw: Vec<u8>,
    /// URL completo della richiesta (per salvare i cookie).
    pub url: String,
    /// Righe `Set-Cookie: ...` da salvare (vuote con `bearer`).
    pub set_cookie_lines: Vec<String>,
    /// `(dove, dettaglio)` per il segnale `protocol_error` (JSON non valido).
    pub protocol_error: Option<(String, String)>,
}

pub fn full_url(base_url: &str, path: &str) -> String {
    if path.contains("://") {
        path.to_string()
    } else {
        format!("{}/{}", base_url.trim_end_matches('/'), path.trim_start_matches('/'))
    }
}

fn fail(error: &str, status: i64, url: String) -> ApiOutcome {
    log::warn("errore di rete", Some(&json!({"error": error})));
    ApiOutcome { ok: false, status, error: error.into(), url, ..Default::default() }
}

pub async fn execute(transport: &dyn Transport, base_url: &str, user_agent: &str, req: ApiRequest) -> ApiOutcome {
    let url = full_url(base_url, &req.path);
    let mut headers = vec![("User-Agent".to_string(), user_agent.to_string()), ("Accept".into(), "application/json".into())];
    if !req.bearer.is_empty() {
        headers.push(("Authorization".into(), format!("Bearer {}", req.bearer)));
    } else if !req.cookie_header.is_empty() {
        headers.push(("Cookie".into(), req.cookie_header.clone()));
    }
    let body = match &req.body {
        Body::None => None,
        Body::Text(s) => Some(s.as_bytes().to_vec()),
        Body::Json(v) => Some(json::stringify(v).into_bytes()),
    };
    if body.is_some() {
        headers.push(("Content-Type".into(), "application/json".into()));
    }
    let http = HttpRequest { method: req.method, url: url.clone(), headers, body };
    let resp = match tokio::time::timeout(TIMEOUT, transport.send(http)).await {
        Ok(Ok(r)) => r,
        _ => return fail("network", 0, url),
    };
    let status = i64::from(resp.status);
    let set_cookie_lines = if req.bearer.is_empty() {
        resp.headers
            .iter()
            .filter(|(k, _)| k.eq_ignore_ascii_case("set-cookie"))
            .map(|(_, v)| format!("Set-Cookie: {v}"))
            .collect()
    } else {
        Vec::new()
    };
    let content_type = resp.header("content-type").map(str::to_lowercase);
    let textual = content_type.as_deref().is_none_or(|c| c.contains("json") || c.contains("text/"));
    let is_json = content_type.as_deref().is_some_and(|c| c.contains("json"));
    let text = if textual { String::from_utf8_lossy(&resp.body).into_owned() } else { String::new() };
    let mut out = ApiOutcome { status, url, set_cookie_lines, raw: resp.body, ..Default::default() };
    let safe_path = redact::url(&req.path);
    if is_json && text.trim().is_empty() {
        out.data = Value::Null;
    } else if is_json {
        match json::parse(&text) {
            Some(v) => out.data = v,
            None if text.trim() == "null" => out.data = Value::Null,
            None => {
                out.error = "bad_json".into();
                log::warn("risposta JSON non valida", Some(&json!({"path": safe_path, "status": status})));
                out.protocol_error = Some((safe_path, format!("JSON non valido (status {status})")));
                return out;
            }
        }
    } else {
        out.data = Value::String(text);
    }
    out.ok = (200..300).contains(&status);
    if !out.ok {
        out.error = "http".into();
        log::warn("richiesta HTTP fallita", Some(&json!({"path": safe_path, "status": status})));
    }
    out
}
