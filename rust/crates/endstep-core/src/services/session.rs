//! Decisioni dell'accesso (come le funzioni statiche di `session.gd`): il resto della sessione
//! (nodi, segnali, cambi di jar) resta nell'autoload GDScript.

use serde_json::Value;

#[derive(Debug, Clone, PartialEq)]
pub enum LoginError {
    /// "Can't reach Endstep…"
    Network,
    /// "Wrong username or password."
    Wrong,
    /// "This account has been banned." più l'eventuale motivo.
    Banned(String),
    /// "Login failed…"
    Other,
}

/// Tipo di errore di un accesso non riuscito, dall'esito della richiesta.
pub fn classify_login(error: &str, status: i64, data: &Value) -> LoginError {
    if error == "network" {
        return LoginError::Network;
    }
    if status == 401 {
        return LoginError::Wrong;
    }
    if status == 403 && looks_banned(data) {
        return LoginError::Banned(ban_reason(data));
    }
    LoginError::Other
}

fn looks_banned(data: &Value) -> bool {
    data.get("banned") == Some(&Value::Bool(true)) || contains_ban_notice(data)
}

fn contains_ban_notice(v: &Value) -> bool {
    match v {
        Value::String(s) => s.contains("ban-notice"),
        Value::Object(m) => m.values().any(contains_ban_notice),
        Value::Array(a) => a.iter().any(contains_ban_notice),
        _ => false,
    }
}

fn ban_reason(data: &Value) -> String {
    match data.get("reason") {
        Some(Value::String(s)) => s.trim().to_string(),
        _ => String::new(),
    }
}

/// L'utente di una risposta riuscita `{user: {...}}`, se c'è.
pub fn user_from(ok: bool, data: &Value) -> Option<Value> {
    if !ok {
        return None;
    }
    data.get("user").filter(|u| u.is_object()).cloned()
}

/// Attesa prima del tentativo `attempt` di recupero dopo 4401 (l'ultimo valore si ripete).
pub fn reauth_wait(backoff: &[f64], attempt: usize) -> f64 {
    backoff.get(attempt.min(backoff.len().saturating_sub(1))).copied().unwrap_or(0.0)
}
