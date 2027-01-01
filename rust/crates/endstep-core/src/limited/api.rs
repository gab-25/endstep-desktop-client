//! Sequenze REST del Limited. Le rotte `/lobbies/…` e `/drafts/…` passano dalla cell del socket
//! (`CellApi`), `POST /api/decks` e le letture del catalogo dal gateway con i cookie. Nessuna
//! scrittura si ripete da sola; l'unica ripresa è il salvataggio con il deck già creato, che
//! ripete solo il claim.

use super::state::{DraftState, Pool, PoolSource, RunPool, parse_pool, parse_run_pool, parse_state};
use crate::net::api_client::{ApiOutcome, Body};
use crate::net::cell_api::{CellApi, SocketCreds};
use crate::net::client::Client;
use crate::net::http::Method;
use serde_json::{Value, json};

type R<T> = Result<T, Box<ApiOutcome>>;

fn check(o: ApiOutcome) -> R<ApiOutcome> {
    if o.ok { Ok(o) } else { Err(Box::new(o)) }
}

/// Risposta 2xx che non ha la forma attesa: si tratta come un errore (stato invariato).
fn unexpected(mut o: ApiOutcome) -> Box<ApiOutcome> {
    o.ok = false;
    if o.error.is_empty() {
        o.error = "unexpected response".into();
    }
    Box::new(o)
}

async fn cell(cells: &CellApi, sock: &SocketCreds, method: Method, path: &str, body: Body) -> R<ApiOutcome> {
    check(cells.request(method, path, body, "", sock).await)
}

fn state_of(o: ApiOutcome) -> R<DraftState> {
    match parse_state(&o.data) {
        Some(s) => Ok(s),
        None => Err(unexpected(o)),
    }
}

/// `POST /lobbies/{id}/start` → draftId.
pub async fn start_draft(cells: &CellApi, sock: &SocketCreds, lobby_id: &str) -> R<String> {
    let o = cell(cells, sock, Method::Post, &format!("/lobbies/{lobby_id}/start"), Body::None).await?;
    match o.data.get("draftId").and_then(Value::as_str) {
        Some(id) if !id.is_empty() => Ok(id.to_string()),
        _ => Err(unexpected(o)),
    }
}

/// `POST /lobbies/{id}/sealed`.
pub async fn start_sealed(cells: &CellApi, sock: &SocketCreds, lobby_id: &str) -> R<()> {
    cell(cells, sock, Method::Post, &format!("/lobbies/{lobby_id}/sealed"), Body::None).await.map(|_| ())
}

/// `GET /lobbies/{id}/draft`.
pub async fn fetch_state(cells: &CellApi, sock: &SocketCreds, lobby_id: &str) -> R<DraftState> {
    state_of(cell(cells, sock, Method::Get, &format!("/lobbies/{lobby_id}/draft"), Body::None).await?)
}

/// `POST /drafts/{id}/pick` → stato successivo.
pub async fn pick(cells: &CellApi, sock: &SocketCreds, draft_id: &str, card_name: &str) -> R<DraftState> {
    let body = Body::Json(json!({"cardName": card_name}));
    state_of(cell(cells, sock, Method::Post, &format!("/drafts/{draft_id}/pick"), body).await?)
}

/// `PUT /drafts/{id}/selection` (selezione provvisoria).
pub async fn select(cells: &CellApi, sock: &SocketCreds, draft_id: &str, card_name: &str) -> R<()> {
    let body = Body::Json(json!({"cardName": card_name}));
    cell(cells, sock, Method::Put, &format!("/drafts/{draft_id}/selection"), body).await.map(|_| ())
}

/// `POST /drafts/{id}/undo` → stato.
pub async fn undo(cells: &CellApi, sock: &SocketCreds, draft_id: &str) -> R<DraftState> {
    state_of(cell(cells, sock, Method::Post, &format!("/drafts/{draft_id}/undo"), Body::None).await?)
}

/// `POST /drafts/{id}/leave`.
pub async fn leave(cells: &CellApi, sock: &SocketCreds, draft_id: &str) -> R<()> {
    cell(cells, sock, Method::Post, &format!("/drafts/{draft_id}/leave"), Body::None).await.map(|_| ())
}

/// Pool del draft (`GET /drafts/{id}/pool`) o del sealed (`GET /lobbies/{id}/sealed-pool`).
pub async fn fetch_pool(cells: &CellApi, sock: &SocketCreds, source: PoolSource, id: &str) -> R<Pool> {
    let path = match source {
        PoolSource::Draft => format!("/drafts/{id}/pool"),
        PoolSource::Sealed => format!("/lobbies/{id}/sealed-pool"),
        PoolSource::Run => return Err(unexpected(ApiOutcome::default())),
    };
    let o = cell(cells, sock, Method::Get, &path, Body::None).await?;
    match parse_pool(&o.data) {
        Some(p) => Ok(p),
        None => Err(unexpected(o)),
    }
}

/// Avanzamento del salvataggio: con `deck_id` già noto si ripete solo il claim.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct SaveProgress {
    pub deck_id: String,
}

#[derive(Debug)]
pub enum SaveError {
    Deck(Box<ApiOutcome>),
    Claim(Box<ApiOutcome>),
}

/// Crea il deck (`POST /api/decks`, se non già fatto) e gli assegna il pool (claim).
pub async fn save_deck(
    client: &Client,
    cells: &CellApi,
    sock: &SocketCreds,
    pool: &Pool,
    body: &Value,
    progress: &mut SaveProgress,
) -> Result<String, SaveError> {
    if progress.deck_id.is_empty() {
        let o = check(client.request(Method::Post, "/api/decks", Body::Json(body.clone()), "").await).map_err(SaveError::Deck)?;
        match o.data.get("id").and_then(Value::as_str) {
            Some(id) if !id.is_empty() => progress.deck_id = id.to_string(),
            _ => return Err(SaveError::Deck(unexpected(o))),
        }
    }
    let (path, claim_body) = match pool.source {
        PoolSource::Draft => (format!("/drafts/{}/pool/claim", pool.id), Body::Json(json!({"deckId": progress.deck_id}))),
        PoolSource::Sealed => (format!("/lobbies/{}/sealed-pool/claim", pool.id), Body::None),
        PoolSource::Run => return Err(SaveError::Claim(unexpected(ApiOutcome::default()))),
    };
    cell(cells, sock, Method::Post, &path, claim_body).await.map_err(SaveError::Claim)?;
    Ok(progress.deck_id.clone())
}

/// `GET /api/forge/formats/draft-editions`.
pub async fn editions(client: &Client) -> R<Value> {
    check(client.request(Method::Get, "/api/forge/formats/draft-editions", Body::None, "").await).map(|o| o.data)
}

/// `GET /api/cubes` (elenco dei cube dell'account).
pub async fn cubes(client: &Client) -> R<Vec<Value>> {
    let o = check(client.request(Method::Get, "/api/cubes", Body::None, "").await)?;
    match o.data.as_array() {
        Some(a) => Ok(a.clone()),
        None => Err(unexpected(o)),
    }
}

/// `GET /api/ranked-draft/run/cards`: pool della run (gateway con i cookie).
pub async fn fetch_run_pool(client: &Client) -> R<RunPool> {
    let o = check(client.request(Method::Get, "/api/ranked-draft/run/cards", Body::None, "").await)?;
    match parse_run_pool(&o.data) {
        Some(p) => Ok(p),
        None => Err(unexpected(o)),
    }
}

#[derive(Debug)]
pub enum RunDeckError {
    /// 400 `deck_illegal`: testo del server (può essere vuoto) e problemi del deck, come testi.
    Illegal(String, Vec<String>),
    Other(Box<ApiOutcome>),
}

/// `PUT /api/ranked-draft/run/deck`.
pub async fn save_run_deck(client: &Client, body: &Value) -> Result<(), RunDeckError> {
    let o = client.request(Method::Put, "/api/ranked-draft/run/deck", Body::Json(body.clone()), "").await;
    if o.ok {
        return Ok(());
    }
    if o.status == 400 && o.data.get("code").and_then(Value::as_str) == Some("deck_illegal") {
        let issues = o
            .data
            .get("issues")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .map(|i| match i {
                        Value::String(t) => t.clone(),
                        Value::Object(m) => match m.get("message").and_then(Value::as_str) {
                            Some(t) => t.to_string(),
                            None => i.to_string(),
                        },
                        other => other.to_string(),
                    })
                    .collect()
            })
            .unwrap_or_default();
        let error = o.data.get("error").and_then(Value::as_str).unwrap_or_default().to_string();
        return Err(RunDeckError::Illegal(error, issues));
    }
    Err(RunDeckError::Other(Box::new(o)))
}
