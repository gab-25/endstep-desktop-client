//! Oscuramento dei segreti prima di scrivere su log, come `redact.gd`. Non modifica mai l'input.
//!
//! Chiavi oscurate (confronto case-insensitive): `SECRET_KEYS`. Nelle stringhe: `ticket=` nelle
//! URL, codici d'invito in `by-code/<codice>` e `/join/<codice>`, token `est1.`/`ecb1.` ovunque,
//! valori delle righe header cookie/set-cookie/authorization.

use regex::{Captures, Regex};
use serde_json::{Map, Value};
use std::sync::LazyLock;

pub const MARK: &str = "<redacted>";
pub const SECRET_KEYS: [&str; 15] = [
    "ticket", "bearer", "socketticket", "password", "turnstiletoken",
    "cookie", "set-cookie", "authorization",
    "access_token", "refresh_token", "token", "accesstoken", "refreshtoken",
    "invite_code", "invitecode",
];

static URL_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)ticket=[^&#\s]*").unwrap());
static TOKEN_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(est1|ecb1)\.[A-Za-z0-9._\-]+").unwrap());
/// Senza lookahead (non supportato dal crate `regex`): si prende la corsa alfanumerica intera e
/// la si oscura solo se lunga da 4 a 16, come `(?![A-Za-z0-9])` in `redact.gd`.
static CODE_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(by-code/|/join/)([A-Za-z0-9]+)").unwrap());
static HEADER_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?im)^([ \t]*(?:cookie|set-cookie|authorization)[ \t]*:)[^\n]*").unwrap()
});

pub fn is_secret_key(key: &str) -> bool {
    let k = key.to_lowercase();
    SECRET_KEYS.contains(&k.as_str())
}

pub fn value(v: &Value) -> Value {
    match v {
        Value::Object(map) => {
            let mut out = Map::new();
            for (k, val) in map {
                let red = if is_secret_key(k) { Value::String(MARK.into()) } else { value(val) };
                out.insert(k.clone(), red);
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(items.iter().map(value).collect()),
        Value::String(s) => Value::String(text(s)),
        other => other.clone(),
    }
}

pub fn text(s: &str) -> String {
    let out = HEADER_RE.replace_all(s, format!("${{1}} {MARK}").as_str());
    let out = URL_RE.replace_all(&out, "ticket=…");
    let out = codes(&out);
    TOKEN_RE.replace_all(&out, MARK).into_owned()
}

pub fn url(u: &str) -> String {
    codes(&URL_RE.replace_all(u, "ticket=…"))
}

fn codes(s: &str) -> String {
    CODE_RE
        .replace_all(s, |c: &Captures| {
            let code = &c[2];
            if (4..=16).contains(&code.len()) {
                format!("{}{MARK}", &c[1])
            } else {
                c[0].to_string()
            }
        })
        .into_owned()
}
