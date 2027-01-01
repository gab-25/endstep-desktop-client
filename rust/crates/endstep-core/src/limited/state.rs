//! Stato del draft (`GET /lobbies/{id}/draft`, risposta di `pick`, payload di `DRAFT_PACK`) e pool
//! (`GET /drafts/{id}/pool`, `GET /lobbies/{id}/sealed-pool`, payload sealed di `DRAFT_COMPLETE`).

use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq)]
pub struct Drafter {
    pub id: String,
    pub name: String,
    pub is_bot: bool,
}

/// Stampa di una carta (`art` del server).
#[derive(Debug, Clone, PartialEq)]
pub struct Printing {
    pub set_code: String,
    pub collector_number: String,
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct DraftState {
    pub draft_id: String,
    pub lobby_id: String,
    pub format: String,
    pub pack_number: i64,
    pub pick_number: i64,
    /// Carte del pacchetto (nomi); vuoto = si aspetta il prossimo.
    pub pack: Vec<String>,
    /// Scelte in ordine, con i doppioni.
    pub picks: Vec<String>,
    pub picks_per_pass: i64,
    pub picks_remaining_in_pack: i64,
    pub total_picks: i64,
    pub timer_seconds: i64,
    pub pick_deadline: Option<i64>,
    pub wait_deadline: Option<i64>,
    pub idle_kick_at: Option<i64>,
    /// Ora del server in ms.
    pub server_now: i64,
    /// None = il tavolo non permette l'annulla.
    pub can_undo: Option<bool>,
    pub players: Vec<Drafter>,
    /// Stampe per nome in minuscolo.
    pub art: BTreeMap<String, Printing>,
    pub is_complete: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PoolSource {
    Draft,
    Sealed,
    /// Run del draft classificato (`GET /api/ranked-draft/run/cards`, id = draftId).
    Run,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Pool {
    pub source: PoolSource,
    /// draftId per il draft, lobbyId per il sealed.
    pub id: String,
    pub cards: Vec<String>,
    pub art: BTreeMap<String, Printing>,
}

fn s(v: &Value, k: &str) -> String {
    v.get(k).and_then(Value::as_str).unwrap_or_default().to_string()
}

/// Intero anche se arriva come decimale (da GDScript `JSON.parse_string`).
fn num(v: &Value) -> Option<i64> {
    v.as_i64().or_else(|| v.as_f64().filter(|f| f.is_finite()).map(|f| f as i64))
}

fn opt_int(v: &Value, k: &str) -> Option<i64> {
    v.get(k).and_then(num)
}

fn int(v: &Value, k: &str) -> i64 {
    opt_int(v, k).unwrap_or(0)
}

fn names(v: &Value, k: &str) -> Vec<String> {
    v.get(k)
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_str).map(String::from).collect())
        .unwrap_or_default()
}

fn art(v: &Value) -> BTreeMap<String, Printing> {
    art_map(v.get("art"))
}

fn art_map(m: Option<&Value>) -> BTreeMap<String, Printing> {
    let mut out = BTreeMap::new();
    if let Some(m) = m.and_then(Value::as_object) {
        for (name, p) in m {
            let set_code = s(p, "setCode");
            if set_code.is_empty() {
                continue;
            }
            let collector_number = match p.get("collectorNumber") {
                Some(Value::String(x)) => x.clone(),
                Some(Value::Number(n)) => num(&Value::Number(n.clone())).map(|i| i.to_string()).unwrap_or_default(),
                _ => String::new(),
            };
            out.insert(name.to_lowercase(), Printing { set_code, collector_number });
        }
    }
    out
}

/// Stato del draft; None senza `draftId` o con un formato diverso da "booster".
pub fn parse_state(v: &Value) -> Option<DraftState> {
    let draft_id = s(v, "draftId");
    if draft_id.is_empty() || s(v, "format") != "booster" {
        return None;
    }
    let players = v
        .get("players")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .map(|p| Drafter { id: s(p, "id"), name: s(p, "name"), is_bot: p.get("isBot") == Some(&Value::Bool(true)) })
                .collect()
        })
        .unwrap_or_default();
    Some(DraftState {
        draft_id,
        lobby_id: s(v, "lobbyId"),
        format: s(v, "format"),
        pack_number: int(v, "packNumber"),
        pick_number: int(v, "pickNumber"),
        pack: names(v, "pack"),
        picks: names(v, "picks"),
        picks_per_pass: int(v, "picksPerPass"),
        picks_remaining_in_pack: int(v, "picksRemainingInPack"),
        total_picks: int(v, "totalPicks"),
        timer_seconds: int(v, "timerSeconds"),
        pick_deadline: opt_int(v, "pickDeadline"),
        wait_deadline: opt_int(v, "waitDeadline"),
        idle_kick_at: opt_int(v, "idleKickAt"),
        server_now: int(v, "serverNow"),
        can_undo: v.get("canUndo").and_then(Value::as_bool),
        players,
        art: art(v),
        is_complete: v.get("isComplete") == Some(&Value::Bool(true)),
    })
}

/// true se `next` va mostrato al posto di `prev` (il sito ignora gli stati più vecchi).
pub fn is_newer(prev: Option<&DraftState>, next: &DraftState) -> bool {
    match prev {
        None => true,
        Some(p) => p.draft_id != next.draft_id || next.server_now >= p.server_now,
    }
}

/// Secondi rimasti a `deadline_ms`, con l'ora locale corretta dallo scarto col server.
pub fn seconds_left(deadline_ms: Option<i64>, server_now_ms: i64, received_local_ms: i64, now_local_ms: i64) -> Option<i64> {
    let deadline = deadline_ms?;
    let server_time = now_local_ms + (server_now_ms - received_local_ms);
    let ms = deadline - server_time;
    Some(if ms <= 0 { 0 } else { (ms + 999) / 1000 })
}

/// Secondi rimasti sotto i quali compare l'avviso di inattività.
pub fn idle_warning_at(timer_seconds: i64) -> i64 {
    60.min(timer_seconds.max(0) / 2)
}

/// Pool del draft (`draftId`) o del sealed (`lobbyId` con `format` "sealed").
pub fn parse_pool(v: &Value) -> Option<Pool> {
    let cards = names(v, "pool");
    let draft_id = s(v, "draftId");
    let (source, id) = if !draft_id.is_empty() {
        (PoolSource::Draft, draft_id)
    } else if s(v, "format") == "sealed" && !s(v, "lobbyId").is_empty() {
        (PoolSource::Sealed, s(v, "lobbyId"))
    } else {
        return None;
    };
    Some(Pool { source, id, cards, art: art(v) })
}

/// Stampa di una carta per nome (senza distinzione di maiuscole).
pub fn printing_of<'a>(art: &'a BTreeMap<String, Printing>, card_name: &str) -> Option<&'a Printing> {
    art.get(&card_name.to_lowercase())
}

/// Deck già salvato nella run (`deck` di `run/cards`).
#[derive(Debug, Clone, PartialEq)]
pub struct RunDeck {
    pub mainboard: Vec<String>,
    pub sideboard: Vec<String>,
}

/// Pool della run: `mode` "pod_draft" o "sealed", deck salvato se c'è.
#[derive(Debug, Clone, PartialEq)]
pub struct RunPool {
    pub pool: Pool,
    pub mode: String,
    pub deck: Option<RunDeck>,
}

/// `{pool, poolArt, deck, mode, draftId}`; stampe da `deck.art` se c'è, altrimenti `poolArt`.
pub fn parse_run_pool(v: &Value) -> Option<RunPool> {
    let cards = v.get("pool")?.as_array()?.iter().filter_map(Value::as_str).map(String::from).collect();
    let deck_v = v.get("deck").filter(|d| d.is_object());
    let art = match deck_v.and_then(|d| d.get("art")).filter(|a| a.as_object().is_some_and(|m| !m.is_empty())) {
        Some(a) => art_map(Some(a)),
        None => art_map(v.get("poolArt")),
    };
    let deck = deck_v.map(|d| RunDeck { mainboard: names(d, "mainboard"), sideboard: names(d, "sideboard") });
    Some(RunPool {
        pool: Pool { source: PoolSource::Run, id: s(v, "draftId"), cards, art },
        mode: s(v, "mode"),
        deck,
    })
}
