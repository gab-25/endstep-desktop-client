//! Parti di `card_catalog.gd` senza oggetti Godot: forma canonica del batch, lettura della
//! risposta, facce dei nomi doppi, URL ammessi, file dei metadati con scadenza, indice delle
//! immagini su disco (le meno usate escono oltre il limite) e download delle immagini. Coda,
//! segnali e texture restano nell'autoload GDScript.

use crate::decks::card_search::encode_component;
use crate::protocol::values::to_str;
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const INFO_VERSION: i64 = 1;
pub const MAX_IMAGE_BYTES: usize = 8 * 1024 * 1024;

/// Percorso di `GET /api/public/v1/cards/batch` in forma canonica: nomi ordinati e unici,
/// `encodeURIComponent` con l'apostrofo come `%27` (lo chiede il server).
pub fn batch_path(names: &[String]) -> String {
    let mut sorted: Vec<&String> = names.iter().collect();
    sorted.sort();
    sorted.dedup();
    let parts: Vec<String> = sorted.iter().map(|n| format!("name={}", encode_component(n).replace('\'', "%27"))).collect();
    format!("/api/public/v1/cards/batch?{}", parts.join("&"))
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct BatchAnswer {
    /// Risposta valida: i nomi mancanti sono sconosciuti al server.
    pub answered: bool,
    /// Risposta riuscita ma di forma inattesa.
    pub unexpected: bool,
    pub found: Vec<(String, Value)>,
}

pub fn parse_batch(ok: bool, data: &Value) -> BatchAnswer {
    let Some(Value::Array(cards)) = data.get("cards").filter(|_| ok) else {
        return BatchAnswer { unexpected: ok, ..Default::default() };
    };
    let found = cards
        .iter()
        .filter_map(|e| {
            let card = e.get("card").filter(|c| c.is_object())?;
            let name = match e.get("name") {
                Some(n) => to_str(n),
                None => card.get("name").map(to_str).unwrap_or_default(),
            };
            Some((name, card.clone()))
        })
        .collect();
    BatchAnswer { answered: true, unexpected: false, found }
}

/// Faccia "A" di un nome doppio "A // B"; `None` se non è un nome doppio.
pub fn front_face(full: &str) -> Option<String> {
    let i = full.find(" // ").filter(|i| *i > 0)?;
    let front = crate::decks::deck_text::strip(&full[..i]);
    (!front.is_empty()).then(|| front.to_string())
}

/// Solo https (o http se ammesso) verso un host dell'elenco, senza credenziali nell'URL.
pub fn url_allowed(url: &str, hosts: &[String], require_https: bool) -> bool {
    let rest = if let Some(r) = url.strip_prefix("https://") {
        r
    } else if let (false, Some(r)) = (require_https, url.strip_prefix("http://")) {
        r
    } else {
        return false;
    };
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let authority = &rest[..end];
    !authority.contains('@') && hosts.iter().any(|h| h == authority)
}

/// File dei metadati `{v, cards: {nome: {t, card}}}`, voci valide per `ttl` secondi.
pub struct InfoFile {
    pub path: PathBuf,
    pub ttl: f64,
}

impl InfoFile {
    /// Voci `(nome, carta, t)` valide e non scadute; vuoto se il file manca o non è valido.
    pub fn load(&self, now: f64) -> Vec<(String, Value, f64)> {
        let Some(d) = std::fs::read_to_string(&self.path).ok().and_then(|t| crate::json::parse(&t)) else { return Vec::new() };
        if crate::protocol::values::to_int(d.get("v").unwrap_or(&Value::Null), -1) != INFO_VERSION {
            return Vec::new();
        }
        let Some(Value::Object(cards)) = d.get("cards") else { return Vec::new() };
        cards
            .iter()
            .filter_map(|(name, e)| {
                let card = e.get("card").filter(|c| c.is_object())?;
                let t = e.get("t").and_then(Value::as_f64)?;
                (now - t <= self.ttl && t <= now + 86400.0).then(|| (name.clone(), card.clone(), t))
            })
            .collect()
    }

    /// Riscrive il file con le voci non scadute (file temporaneo e rinomina).
    pub fn save(&self, entries: &[(String, Value, f64)], now: f64) {
        let mut cards = Map::new();
        for (name, card, t) in entries {
            if now - t <= self.ttl {
                cards.insert(name.clone(), json!({"t": t, "card": card}));
            }
        }
        if let Some(dir) = self.path.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        let tmp = self.path.with_extension("json.tmp");
        let body = crate::json::stringify(&json!({"v": INFO_VERSION, "cards": cards}));
        if std::fs::write(&tmp, body).is_ok() {
            let _ = std::fs::rename(&tmp, &self.path);
        }
    }
}

/// Indice delle immagini su disco (`index.json`: `{file: {u: uso, s: byte}}`), allineato ai file
/// presenti all'apertura. Oltre il limite escono le meno usate.
pub struct DiskIndex {
    dir: PathBuf,
    index: HashMap<String, (i64, i64)>,
    total: i64,
    use_seq: i64,
    dirty: bool,
}

impl DiskIndex {
    pub fn open(dir: &Path) -> DiskIndex {
        let _ = std::fs::create_dir_all(dir);
        let saved = std::fs::read_to_string(dir.join("index.json")).ok().and_then(|t| crate::json::parse(&t)).unwrap_or(Value::Null);
        let mut idx = DiskIndex { dir: dir.to_path_buf(), index: HashMap::new(), total: 0, use_seq: 0, dirty: false };
        if let Ok(entries) = std::fs::read_dir(dir) {
            for e in entries.flatten() {
                let name = e.file_name().to_string_lossy().into_owned();
                if !name.ends_with(".jpg") {
                    continue;
                }
                let size = e.metadata().map(|m| m.len() as i64).unwrap_or(0);
                let u = saved.get(&name).and_then(|s| s.get("u")).map(|u| crate::protocol::values::to_int(u, 0)).unwrap_or(0);
                idx.index.insert(name, (u, size));
                idx.total += size;
                idx.use_seq = idx.use_seq.max(u);
            }
        }
        idx
    }

    pub fn total(&self) -> i64 {
        self.total
    }

    /// `(uso, byte)` di un file.
    pub fn entry(&self, file: &str) -> Option<(i64, i64)> {
        self.index.get(file).copied()
    }

    pub fn path(&self, file: &str) -> PathBuf {
        self.dir.join(file)
    }

    pub fn touch(&mut self, file: &str) {
        self.use_seq += 1;
        if let Some(e) = self.index.get_mut(file) {
            e.0 = self.use_seq;
            self.dirty = true;
        }
    }

    /// Scrive il file, lo segna come appena usato ed elimina le meno usate oltre `max_bytes`
    /// (mai il file appena scritto). Salva l'indice.
    pub fn store(&mut self, file: &str, body: &[u8], max_bytes: i64) {
        if std::fs::write(self.dir.join(file), body).is_err() {
            return;
        }
        if let Some((_, s)) = self.index.get(file) {
            self.total -= s;
        }
        self.use_seq += 1;
        self.index.insert(file.into(), (self.use_seq, body.len() as i64));
        self.total += body.len() as i64;
        self.dirty = true;
        while self.total > max_bytes {
            let oldest = self.index.iter().filter(|(k, _)| *k != file).min_by_key(|(_, (u, _))| *u).map(|(k, _)| k.clone());
            let Some(k) = oldest else { break };
            let _ = std::fs::remove_file(self.dir.join(&k));
            if let Some((_, s)) = self.index.remove(&k) {
                self.total -= s;
            }
        }
        self.save();
    }

    /// Toglie un file (per esempio un'immagine illeggibile).
    pub fn forget(&mut self, file: &str) {
        let _ = std::fs::remove_file(self.dir.join(file));
        if let Some((_, s)) = self.index.remove(file) {
            self.total -= s;
            self.dirty = true;
        }
    }

    pub fn save(&mut self) {
        if !self.dirty {
            return;
        }
        let map: Map<String, Value> = self.index.iter().map(|(k, (u, s))| (k.clone(), json!({"u": u, "s": s}))).collect();
        if std::fs::write(self.dir.join("index.json"), crate::json::stringify(&Value::Object(map))).is_ok() {
            self.dirty = false;
        }
    }
}

/// Scarica un'immagine: niente redirect (aggirerebbero gli host ammessi), 30 s, al massimo 8 MiB.
pub async fn download(url: &str) -> Option<Vec<u8>> {
    let client = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(30))
        .build()
        .ok()?;
    let mut resp = client.get(url).header("User-Agent", "EndstepDesktop").send().await.ok()?;
    if resp.status().as_u16() != 200 {
        return None;
    }
    let mut body = Vec::new();
    while let Some(chunk) = resp.chunk().await.ok()? {
        body.extend_from_slice(&chunk);
        if body.len() > MAX_IMAGE_BYTES {
            return None;
        }
    }
    Some(body)
}
