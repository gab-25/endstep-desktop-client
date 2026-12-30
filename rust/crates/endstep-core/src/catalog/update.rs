//! Aggiornamento del catalogo da Scryfall: al più un controllo ogni 7 giorni, nuovo scaricamento
//! solo se `updated_at` è cambiato. Un errore lascia intatti il catalogo e lo stato precedenti.

use super::card::{CatalogError, FILE_VERSION, tmp_path};
use super::convert::convert_bulk;
use crate::net::http::{HttpRequest, Method, Transport};
use crate::runtime::Clock;
use crate::services::card_catalog::url_allowed;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

pub const CHECK_EVERY_SECS: f64 = 604800.0;
pub const BULK_URL: &str = "https://api.scryfall.com/bulk-data/oracle-cards";
pub const USER_AGENT: &str = "EndstepDesktop/1.0";
const DOWNLOAD_HOST: &str = "data.scryfall.io";

/// Cartella del catalogo (`user://cache/catalog`).
pub struct CatalogDir {
    pub dir: PathBuf,
}

impl CatalogDir {
    pub fn cards_path(&self) -> PathBuf {
        self.dir.join("cards.json.gz")
    }

    pub fn state_path(&self) -> PathBuf {
        self.dir.join("state.json")
    }

    pub fn bulk_path(&self) -> PathBuf {
        self.dir.join("bulk.json.tmp")
    }

    /// Stato salvato; quello di default se manca, non si legge o è di un'altra versione.
    pub fn load_state(&self) -> UpdateState {
        std::fs::read(self.state_path())
            .ok()
            .and_then(|b| serde_json::from_slice::<UpdateState>(&b).ok())
            .filter(|s| s.version == FILE_VERSION)
            .unwrap_or_default()
    }

    fn save_state(&self, st: &UpdateState) -> Result<(), CatalogError> {
        let p = self.state_path();
        let tmp = tmp_path(&p);
        let body = serde_json::to_vec(st).map_err(|_| CatalogError::Io)?;
        std::fs::write(&tmp, body).and_then(|_| std::fs::rename(&tmp, &p)).map_err(|_| {
            let _ = std::fs::remove_file(&tmp);
            CatalogError::Io
        })
    }
}

#[derive(Serialize, Deserialize, Default, Debug, Clone, PartialEq)]
pub struct UpdateState {
    pub version: u32,
    pub updated_at: String,
    /// Secondi Unix dell'ultimo controllo riuscito.
    pub checked_at: f64,
}

#[derive(Debug, PartialEq)]
pub enum UpdateOutcome {
    /// Controllo fatto, nessuna versione nuova.
    UpToDate,
    /// Catalogo nuovo scritto su disco.
    Updated,
    /// Controllo non ancora dovuto: nessuna richiesta.
    Skipped,
    /// Errore (motivo per il log); catalogo e stato invariati.
    Failed(String),
}

/// Risposta di `bulk-data/oracle-cards`: `download_uri` (array JSON) non c'è più nelle risposte
/// recenti, che hanno solo `jsonl_download_uri` (JSON Lines gzip); si usa il primo presente.
#[derive(Deserialize)]
struct BulkMeta {
    #[serde(default)]
    download_uri: Option<String>,
    #[serde(default)]
    jsonl_download_uri: Option<String>,
    updated_at: String,
}

fn request(url: &str) -> HttpRequest {
    HttpRequest {
        method: Method::Get,
        url: url.to_string(),
        headers: vec![("User-Agent".into(), USER_AGENT.into()), ("Accept".into(), "application/json".into())],
        body: None,
    }
}

/// Controlla ed eventualmente scarica il catalogo. `have_catalog`: c'è già un catalogo valido
/// (senza, il controllo si fa sempre e si scarica anche se `updated_at` non è cambiato).
pub async fn update(dir: &CatalogDir, transport: &dyn Transport, clock: &dyn Clock, have_catalog: bool) -> UpdateOutcome {
    let now = clock.unix_secs();
    let old = dir.load_state();
    if have_catalog && now - old.checked_at < CHECK_EVERY_SECS && old.checked_at <= now {
        return UpdateOutcome::Skipped;
    }
    if std::fs::create_dir_all(&dir.dir).is_err() {
        return UpdateOutcome::Failed("cartella del catalogo non scrivibile".into());
    }
    let resp = match transport.send(request(BULK_URL)).await {
        Ok(r) if r.status == 200 => r,
        Ok(r) => return UpdateOutcome::Failed(format!("bulk-data: stato {}", r.status)),
        Err(_) => return UpdateOutcome::Failed("bulk-data: rete".into()),
    };
    let meta: BulkMeta = match serde_json::from_slice(&resp.body) {
        Ok(m) => m,
        Err(_) => return UpdateOutcome::Failed("bulk-data: risposta inattesa".into()),
    };
    let Some(uri) = meta.download_uri.clone().or_else(|| meta.jsonl_download_uri.clone()) else {
        return UpdateOutcome::Failed("bulk-data: nessun indirizzo di scaricamento".into());
    };
    let fresh = UpdateState { version: FILE_VERSION, updated_at: meta.updated_at.clone(), checked_at: now };
    if have_catalog && meta.updated_at == old.updated_at {
        return match dir.save_state(&fresh) {
            Ok(()) => UpdateOutcome::UpToDate,
            Err(_) => UpdateOutcome::Failed("stato non scrivibile".into()),
        };
    }
    if !url_allowed(&uri, &[DOWNLOAD_HOST.to_string()], true) {
        return UpdateOutcome::Failed(format!("indirizzo di scaricamento non ammesso: {uri}"));
    }
    let bulk = dir.bulk_path();
    let out = match transport.download(request(&uri), &bulk).await {
        Ok(200) => match convert_bulk(&bulk, &dir.cards_path()) {
            Ok(_) => match dir.save_state(&fresh) {
                Ok(()) => UpdateOutcome::Updated,
                Err(_) => UpdateOutcome::Failed("stato non scrivibile".into()),
            },
            Err(e) => UpdateOutcome::Failed(format!("conversione: {e:?}")),
        },
        Ok(s) => UpdateOutcome::Failed(format!("download: stato {s}")),
        Err(_) => UpdateOutcome::Failed("download: rete".into()),
    };
    let _ = std::fs::remove_file(&bulk);
    out
}
