//! Cookie jar minimale (host, dominio, path, Secure, scadenza), come `cookie_jar.gd`. Si salva
//! cifrato su file (AES-256-GCM): la chiave deriva da un id della macchina, quindi è solo un
//! offuscamento del file, non una protezione contro chi ha accesso alla macchina.

use aes_gcm::aead::{Aead, AeadCore, KeyInit, OsRng};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use chrono::NaiveDate;
use serde_json::{Value, json};
use indexmap::IndexMap;
use std::path::Path;

/// Un cookie uguale con una scadenza spostata di meno di così non conta come cambiato.
pub const EXPIRY_SLACK_SECS: f64 = 60.0;
const MAGIC: &[u8; 4] = b"ESJ1";

#[derive(Debug, Clone, PartialEq)]
pub struct Url {
    pub scheme: String,
    pub host: String,
    pub port: i64,
    pub path: String,
}

pub fn parse_url(url: &str) -> Url {
    let (scheme, rest) = match url.find("://") {
        Some(i) => (url[..i].to_lowercase(), &url[i + 3..]),
        None => ("http".to_string(), url),
    };
    let (hostport, mut path) = match rest.find('/') {
        Some(i) => (&rest[..i], rest[i..].to_string()),
        None => (rest, "/".to_string()),
    };
    for sep in ['?', '#'] {
        if let Some(q) = path.find(sep) {
            path.truncate(q);
        }
    }
    let mut host = hostport.to_string();
    let mut port = if scheme == "https" { 443 } else { 80 };
    if let Some(colon) = hostport.rfind(':')
        && !hostport.ends_with(']')
    {
        host = hostport[..colon].to_string();
        port = hostport[colon + 1..].parse().unwrap_or(0);
    }
    Url { scheme, host: host.to_lowercase(), port, path }
}

#[derive(Debug, Clone, PartialEq)]
struct Cookie {
    name: String,
    value: String,
    domain: String,
    host_only: bool,
    path: String,
    secure: bool,
    /// Secondi Unix; 0 = cookie di sessione; negativo = da cancellare.
    expires: f64,
}

impl Cookie {
    fn key(&self) -> String {
        format!("{}|{}|{}", self.domain, self.path, self.name)
    }

    fn to_value(&self) -> Value {
        json!({"name": self.name, "value": self.value, "domain": self.domain, "host_only": self.host_only,
            "path": self.path, "secure": self.secure, "expires": self.expires})
    }

    fn from_value(v: &Value) -> Option<Cookie> {
        Some(Cookie {
            name: v.get("name")?.as_str()?.into(),
            value: v.get("value")?.as_str()?.into(),
            domain: v.get("domain")?.as_str()?.into(),
            host_only: v.get("host_only")?.as_bool()?,
            path: v.get("path")?.as_str()?.into(),
            secure: v.get("secure")?.as_bool()?,
            expires: v.get("expires")?.as_f64()?,
        })
    }

    fn same(&self, other: &Cookie) -> bool {
        self.value == other.value
            && self.secure == other.secure
            && self.host_only == other.host_only
            && (self.expires == 0.0) == (other.expires == 0.0)
            && (self.expires - other.expires).abs() < EXPIRY_SLACK_SECS
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct CookieJar {
    cookies: IndexMap<String, Cookie>,
}

impl CookieJar {
    /// Applica le righe `Set-Cookie: ...` di una risposta; true se il jar è cambiato.
    pub fn store_from_headers(&mut self, url: &str, headers: &[String], now: f64) -> bool {
        let u = parse_url(url);
        let mut any = false;
        for h in headers {
            let Some(idx) = h.find(':') else { continue };
            if !h[..idx].trim().eq_ignore_ascii_case("set-cookie") {
                continue;
            }
            if self.store_one(&u, h[idx + 1..].trim(), now) {
                any = true;
            }
        }
        any
    }

    fn store_one(&mut self, u: &Url, line: &str, now: f64) -> bool {
        let mut parts = line.split(';');
        let nv = parts.next().unwrap_or("");
        let Some(eq) = nv.find('=').filter(|e| *e > 0) else { return false };
        let mut c = Cookie {
            name: nv[..eq].trim().into(),
            value: nv[eq + 1..].trim().into(),
            domain: u.host.clone(),
            host_only: true,
            path: default_path(&u.path),
            secure: false,
            expires: 0.0,
        };
        let mut max_age_set = false;
        for attr in parts {
            let attr = attr.trim();
            let (an, av) = match attr.find('=') {
                Some(ae) => (attr[..ae].trim().to_lowercase(), attr[ae + 1..].trim()),
                None => (attr.to_lowercase(), ""),
            };
            match an.as_str() {
                "domain" => {
                    let d = av.trim_start_matches('.').to_lowercase();
                    if !d.is_empty() && (u.host == d || u.host.ends_with(&format!(".{d}"))) {
                        c.domain = d;
                        c.host_only = false;
                    } else if !d.is_empty() {
                        return false;
                    }
                }
                "path" if av.starts_with('/') => c.path = av.into(),
                "secure" => c.secure = true,
                "max-age" => {
                    if let Some(n) = valid_int(av) {
                        max_age_set = true;
                        c.expires = if n > 0 { now + n as f64 } else { -1.0 };
                    }
                }
                "expires" if !max_age_set => {
                    if let Some(t) = parse_http_date(av) {
                        c.expires = if t > now { t } else { -1.0 };
                    }
                }
                _ => {}
            }
        }
        let key = c.key();
        if c.expires < 0.0 || (c.expires > 0.0 && c.expires <= now) {
            return self.cookies.shift_remove(&key).is_some();
        }
        if self.cookies.get(&key).is_some_and(|old| old.same(&c)) {
            return false;
        }
        self.cookies.insert(key, c);
        true
    }

    /// Valore dell'intestazione `Cookie` per `url`; i path più lunghi prima.
    pub fn header_for(&self, url: &str, now: f64) -> String {
        let u = parse_url(url);
        let mut out: Vec<&Cookie> = self
            .cookies
            .values()
            .filter(|c| !(c.expires > 0.0 && c.expires <= now))
            .filter(|c| !(c.secure && u.scheme != "https"))
            .filter(|c| {
                if c.host_only {
                    u.host == c.domain
                } else {
                    u.host == c.domain || u.host.ends_with(&format!(".{}", c.domain))
                }
            })
            .filter(|c| path_match(&u.path, &c.path))
            .collect();
        out.sort_by_key(|c| std::cmp::Reverse(c.path.len()));
        out.iter().map(|c| format!("{}={}", c.name, c.value)).collect::<Vec<_>>().join("; ")
    }

    pub fn clear(&mut self) {
        self.cookies.clear();
    }

    pub fn is_empty(&self) -> bool {
        self.cookies.is_empty()
    }

    /// Salva i cookie non scaduti (anche quelli di sessione), cifrati.
    pub fn save(&self, path: &Path, key: &[u8; 32], now: f64) -> std::io::Result<()> {
        let keep: Vec<Value> = self
            .cookies
            .values()
            .filter(|c| c.expires == 0.0 || c.expires > now)
            .map(Cookie::to_value)
            .collect();
        let plain = Value::Array(keep).to_string();
        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
        let nonce = Aes256Gcm::generate_nonce(&mut OsRng);
        let data = cipher.encrypt(&nonce, plain.as_bytes()).map_err(|_| std::io::Error::other("cifratura"))?;
        let mut out = MAGIC.to_vec();
        out.extend_from_slice(&nonce);
        out.extend_from_slice(&data);
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        std::fs::write(path, out)
    }

    /// Jar dal file; un file illeggibile (altra macchina, corrotto, formato vecchio) si elimina
    /// e si riparte da un jar vuoto.
    pub fn load(path: &Path, key: &[u8; 32], now: f64) -> CookieJar {
        let mut jar = CookieJar::default();
        let Ok(bytes) = std::fs::read(path) else { return jar };
        match decrypt(&bytes, key) {
            Some(Value::Array(list)) => {
                for c in list.iter().filter_map(Cookie::from_value) {
                    if c.expires == 0.0 || c.expires > now {
                        jar.cookies.insert(c.key(), c);
                    }
                }
            }
            _ => {
                crate::log::warn("cookie jar: file non decifrabile, eliminato", None);
                let _ = std::fs::remove_file(path);
            }
        }
        jar
    }
}

fn decrypt(bytes: &[u8], key: &[u8; 32]) -> Option<Value> {
    if bytes.len() < 4 + 12 || &bytes[..4] != MAGIC {
        return None;
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
    let nonce = Nonce::from_slice(&bytes[4..16]);
    let plain = cipher.decrypt(nonce, &bytes[16..]).ok()?;
    serde_json::from_slice(&plain).ok()
}

fn valid_int(s: &str) -> Option<i64> {
    let digits = s.strip_prefix(['+', '-']).unwrap_or(s);
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    s.parse().ok()
}

fn default_path(req_path: &str) -> String {
    if !req_path.starts_with('/') {
        return "/".into();
    }
    match req_path.rfind('/') {
        Some(i) if i > 0 => req_path[..i].into(),
        _ => "/".into(),
    }
}

fn path_match(req: &str, cp: &str) -> bool {
    if req == cp {
        return true;
    }
    req.starts_with(cp) && (cp.ends_with('/') || req[cp.len()..].starts_with('/'))
}

/// "Wed, 21 Oct 2015 07:28:00 GMT" oppure "Wed, 21-Oct-2015 07:28:00 GMT"; `None` se non valida.
fn parse_http_date(s: &str) -> Option<f64> {
    const MONTHS: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
    let replaced = s.replace(',', " ");
    let tokens: Vec<&str> = replaced.split(' ').filter(|t| !t.is_empty()).collect();
    let (day, mon, mut year, time) = if tokens.len() >= 3 && tokens[1].contains('-') {
        let dmy: Vec<&str> = tokens[1].split('-').collect();
        if dmy.len() != 3 {
            return None;
        }
        (dmy[0].to_string(), dmy[1].to_string(), dmy[2].to_string(), tokens[2])
    } else if tokens.len() >= 5 {
        (tokens[1].to_string(), tokens[2].to_string(), tokens[3].to_string(), tokens[4])
    } else {
        return None;
    };
    if year.len() == 2 {
        let y: i64 = year.parse().ok()?;
        year = format!("{}{year}", if y >= 70 { "19" } else { "20" });
    }
    let m = MONTHS.iter().position(|x| mon.get(..3).is_some_and(|p| p.eq_ignore_ascii_case(x)))?;
    let hms: Vec<&str> = time.split(':').collect();
    if hms.len() != 3 {
        return None;
    }
    let date = NaiveDate::from_ymd_opt(valid_int(&year)? as i32, m as u32 + 1, valid_int(&day)? as u32)?;
    let dt = date.and_hms_opt(hms[0].parse().ok()?, hms[1].parse().ok()?, hms[2].parse().ok()?)?;
    Some(dt.and_utc().timestamp() as f64)
}
