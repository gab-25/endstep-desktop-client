//! `LimitedCore`: regole e chiamate del Limited (fase 4, progetto B) per l'autoload `Draft` e
//! le schermate. Stati e pool sono `Dictionary` con le chiavi JSON del server; agli stati si
//! aggiunge `received_ms` (ora locale Unix in ms alla ricezione) per il timer.

use crate::convert::{array_items, json_to_variant, variant_to_json};
use crate::net::api_client::ApiClientCore;
use crate::net::api_errors::describe_text;
use crate::net::api_result::ApiResult;
use crate::net::cell_api::CellApiCore;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::limited::{self as core, Pool, PoolSource, Printing, RunDeckError, RunPool, SaveError, SaveProgress, api};
use endstep_core::net::api_client::ApiOutcome;
use endstep_core::runtime::{EventPayload, TargetId};
use godot::classes::{Time, TranslationServer};
use godot::prelude::*;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

fn now_ms() -> i64 {
    (Time::singleton().get_unix_time_from_system() * 1000.0) as i64
}

fn strings(v: &Variant) -> Vec<String> {
    array_items(v).iter().map(|x| x.to_string()).collect()
}

fn state_variant(v: &Value) -> Variant {
    let mut out = v.clone();
    out["received_ms"] = json!(now_ms());
    json_to_variant(&out)
}

fn art_json(art: &BTreeMap<String, Printing>) -> Value {
    let mut m = serde_json::Map::new();
    for (k, p) in art {
        m.insert(k.clone(), json!({"setCode": p.set_code, "collectorNumber": p.collector_number}));
    }
    Value::Object(m)
}

fn pool_json(p: &Pool) -> Value {
    let source = match p.source {
        PoolSource::Sealed => "sealed",
        PoolSource::Run => "run",
        PoolSource::Draft => "draft",
    };
    json!({"source": source, "id": p.id, "cards": p.cards, "art": art_json(&p.art)})
}

/// Pool dal `Dictionary` di `parse_pool` (`{source, id, cards, art}`).
fn pool_of(d: &VarDictionary) -> Pool {
    let v = variant_to_json(&d.to_variant());
    let source = match v.get("source").and_then(Value::as_str) {
        Some("sealed") => PoolSource::Sealed,
        Some("run") => PoolSource::Run,
        _ => PoolSource::Draft,
    };
    let mut art = BTreeMap::new();
    if let Some(m) = v.get("art").and_then(Value::as_object) {
        for (k, p) in m {
            let set_code = p.get("setCode").and_then(Value::as_str).unwrap_or_default().to_string();
            let collector_number = p.get("collectorNumber").and_then(Value::as_str).unwrap_or_default().to_string();
            if !set_code.is_empty() {
                art.insert(k.to_lowercase(), Printing { set_code, collector_number });
            }
        }
    }
    let cards = v.get("cards").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).map(String::from).collect()).unwrap_or_default();
    Pool { source, id: v.get("id").and_then(Value::as_str).unwrap_or_default().to_string(), cards, art }
}

/// Pool della run: quello di `pool_json` più `mode` e `deck` (`{mainboard, sideboard}` o null).
fn run_pool_json(p: &RunPool) -> Value {
    let mut v = pool_json(&p.pool);
    v["mode"] = json!(p.mode);
    v["deck"] = match &p.deck {
        Some(d) => json!({"mainboard": d.mainboard, "sideboard": d.sideboard}),
        None => Value::Null,
    };
    v
}

fn basics_of(d: &VarDictionary) -> Vec<(String, i64)> {
    core::BASICS
        .iter()
        .map(|b| (b.to_string(), d.get(*b).and_then(|v| v.try_to::<i64>().ok()).unwrap_or(0)))
        .collect()
}

fn state_of(v: &Variant) -> Option<core::DraftState> {
    if v.is_nil() {
        return None;
    }
    core::parse_state(&variant_to_json(v))
}

pub(crate) type Slot<T> = Arc<Mutex<Option<T>>>;

/// Operazione il cui risultato lo prepara il task (in `slot`) e lo converte `map` sul thread
/// principale.
pub(crate) fn slot_operation<T: Send + 'static>(map: impl FnOnce(T) -> Variant + 'static) -> (TargetId, Signal, Slot<T>) {
    let slot: Slot<T> = Arc::new(Mutex::new(None));
    let read = slot.clone();
    let (id, signal) = new_operation(move |_| {
        let v = read.lock().unwrap_or_else(|e| e.into_inner()).take();
        v.map(map).unwrap_or_default()
    });
    (id, signal, slot)
}

pub(crate) fn spawn<T: Send + 'static>(id: TargetId, slot: Slot<T>, fut: impl std::future::Future<Output = T> + Send + 'static) {
    let tx = with_runtime(|rt| rt.sender());
    crate::runtime::spawn_operation(
        id,
        async move {
            let r = fut.await;
            *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(r);
            tx.send(id, EventPayload::OperationDone(Value::Null));
        },
        EventPayload::OperationDone(Value::Null),
    );
}

/// `{ok, status, error, data}`; `error` con il testo del sito per `what` e quello del server.
fn result_dict(r: Result<Variant, Box<ApiOutcome>>, what: &str) -> Variant {
    let mut d = VarDictionary::new();
    match r {
        Ok(data) => {
            d.set("ok", true);
            d.set("status", 200);
            d.set("error", "");
            d.set("data", &data);
        }
        Err(o) => {
            d.set("ok", false);
            d.set("status", o.status);
            d.set("error", describe_text(&tr(what), &ApiResult::from_outcome(&o)).as_str());
            d.set("data", &json_to_variant(&o.data));
        }
    }
    d.to_variant()
}

/// Operazione su una cell con un risultato JSON convertito da `conv`.
fn cell_op<F, T>(cells: &Gd<CellApiCore>, what: &'static str, conv: fn(T) -> Variant, f: F) -> Signal
where
    F: FnOnce(Arc<endstep_core::net::cell_api::CellApi>, endstep_core::net::cell_api::SocketCreds) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<T, Box<ApiOutcome>>> + Send>>,
    T: Send + 'static,
{
    crate::core::log::logger();
    let (core, sock) = {
        let c = cells.bind();
        (c.core.clone(), c.socket_creds())
    };
    let (id, signal, slot) = slot_operation(move |r: Result<T, Box<ApiOutcome>>| result_dict(r.map(conv), what));
    spawn(id, slot, f(core, sock));
    signal
}

fn conv_state(s: core::DraftState) -> Variant {
    // Lo stato si rimanda con le chiavi del server: si ricostruisce dal modello del core.
    let players: Vec<Value> = s.players.iter().map(|p| json!({"id": p.id, "name": p.name, "isBot": p.is_bot})).collect();
    let v = json!({
        "draftId": s.draft_id, "lobbyId": s.lobby_id, "format": s.format,
        "packNumber": s.pack_number, "pickNumber": s.pick_number, "pack": s.pack, "picks": s.picks,
        "picksPerPass": s.picks_per_pass, "picksRemainingInPack": s.picks_remaining_in_pack,
        "totalPicks": s.total_picks, "timerSeconds": s.timer_seconds, "pickDeadline": s.pick_deadline,
        "waitDeadline": s.wait_deadline, "idleKickAt": s.idle_kick_at, "serverNow": s.server_now,
        "canUndo": s.can_undo, "players": players, "art": art_json(&s.art), "isComplete": s.is_complete,
    });
    state_variant(&v)
}

fn conv_unit(_: ()) -> Variant {
    Variant::nil()
}

fn conv_string(s: String) -> Variant {
    GString::from(s.as_str()).to_variant()
}

fn conv_pool(p: Pool) -> Variant {
    json_to_variant(&pool_json(&p))
}

fn conv_json(v: Value) -> Variant {
    json_to_variant(&v)
}

fn conv_list(v: Vec<Value>) -> Variant {
    json_to_variant(&Value::Array(v))
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct LimitedCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl LimitedCore {
    // --- stato e pool ----------------------------------------------------------------------------

    /// Stato del draft (con `received_ms`) o null (niente `draftId`, formato non booster).
    #[func]
    fn parse_state(v: Variant) -> Variant {
        match state_of(&v) {
            Some(s) => conv_state(s),
            None => Variant::nil(),
        }
    }

    #[func]
    fn is_newer(prev: Variant, next: VarDictionary) -> bool {
        match state_of(&next.to_variant()) {
            Some(n) => core::is_newer(state_of(&prev).as_ref(), &n),
            None => false,
        }
    }

    /// Secondi rimasti a `pickDeadline` (int) o null senza scadenza.
    #[func]
    fn seconds_left(state: VarDictionary, now_local_ms: i64) -> Variant {
        let int = |k: &str| state.get(k).and_then(|v| v.try_to::<i64>().ok().or_else(|| v.try_to::<f64>().ok().map(|f| f as i64)));
        match core::seconds_left(int("pickDeadline"), int("serverNow").unwrap_or(0), int("received_ms").unwrap_or(now_local_ms), now_local_ms) {
            Some(n) => n.to_variant(),
            None => Variant::nil(),
        }
    }

    #[func]
    fn idle_warning_at(timer: i64) -> i64 {
        core::idle_warning_at(timer)
    }

    /// `{source: "draft"|"sealed", id, cards, art}` o null.
    #[func]
    fn parse_pool(v: Variant) -> Variant {
        if v.is_nil() {
            return Variant::nil();
        }
        match core::parse_pool(&variant_to_json(&v)) {
            Some(p) => conv_pool(p),
            None => Variant::nil(),
        }
    }

    /// `{setCode, collectorNumber}` o `{}`.
    #[func]
    fn printing_of(art: VarDictionary, name: GString) -> VarDictionary {
        art.get(name.to_string().to_lowercase().as_str()).and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default()
    }

    // --- tavolo ----------------------------------------------------------------------------------

    /// "" se il tavolo si può avviare, "variant" (Winston, Richman) o "tournament".
    #[func]
    fn blocked(config: VarDictionary) -> GString {
        GString::from(match core::blocked(&variant_to_json(&config.to_variant())) {
            Some(core::Blocked::Variant) => "variant",
            Some(core::Blocked::Tournament) => "tournament",
            None => "",
        })
    }

    #[func]
    fn pack_source_body(source: GString, sets: Variant, packs: i64, sealed: bool, cube_id: GString) -> VarDictionary {
        let v = core::pack_source_body(&source.to_string(), &strings(&sets), packs, sealed, &cube_id.to_string());
        json_to_variant(&v).to()
    }

    #[func]
    fn reset_body(source: GString, packs: i64) -> VarDictionary {
        json_to_variant(&core::reset_body(&source.to_string(), packs)).to()
    }

    #[func]
    fn has_custom_settings(config: VarDictionary) -> bool {
        core::has_custom_settings(&variant_to_json(&config.to_variant()))
    }

    #[func]
    fn summary(config: VarDictionary) -> GString {
        GString::from(core::summary(&variant_to_json(&config.to_variant())).as_str())
    }

    /// `{recent, all}` da `draft-editions`.
    #[func]
    fn editions(v: Variant) -> VarDictionary {
        let (recent, all) = core::editions(&variant_to_json(&v));
        json_to_variant(&json!({"recent": recent, "all": all})).to()
    }

    // --- costruzione -----------------------------------------------------------------------------

    /// `{deck, pool}` iniziali.
    #[func]
    fn initial_split(pool: VarDictionary, on_side: Variant) -> VarDictionary {
        let (deck, rest) = core::initial_split(&pool_of(&pool), &strings(&on_side));
        json_to_variant(&json!({"deck": deck, "pool": rest})).to()
    }

    #[func]
    fn deck_name(source: GString, date: GString) -> GString {
        let s = if source == "sealed" { PoolSource::Sealed } else { PoolSource::Draft };
        GString::from(core::deck_name(s, &date.to_string()).as_str())
    }

    /// Corpo di `POST /api/decks`; `basics` = nome → copie.
    #[func]
    fn deck_body(pool: VarDictionary, name: GString, deck: Variant, sideboard: Variant, basics: VarDictionary) -> VarDictionary {
        let p = pool_of(&pool);
        let v = core::deck_body(p.source, &name.to_string(), &strings(&deck), &strings(&sideboard), &basics_of(&basics), &p.art);
        json_to_variant(&v).to()
    }

    #[func]
    fn deck_count(deck: Variant, basics: VarDictionary) -> i64 {
        core::deck_count(&strings(&deck), &basics_of(&basics)) as i64
    }

    #[func]
    fn can_save(deck: Variant, basics: VarDictionary) -> bool {
        core::can_save(&strings(&deck), &basics_of(&basics))
    }

    #[func]
    fn basics() -> PackedStringArray {
        core::BASICS.iter().map(|b| GString::from(*b)).collect()
    }

    #[func]
    fn min_deck() -> i64 {
        core::MIN_DECK as i64
    }

    // --- operazioni (il Signal emette {ok, status, error, data}) ---------------------------------

    #[func]
    fn start_draft(cells: Gd<CellApiCore>, lobby_id: GString) -> Signal {
        let id = lobby_id.to_string();
        cell_op(&cells, "Failed to start draft", conv_string, move |c, s| Box::pin(async move { api::start_draft(&c, &s, &id).await }))
    }

    #[func]
    fn start_sealed(cells: Gd<CellApiCore>, lobby_id: GString) -> Signal {
        let id = lobby_id.to_string();
        cell_op(&cells, "Failed to start sealed", conv_unit, move |c, s| Box::pin(async move { api::start_sealed(&c, &s, &id).await }))
    }

    #[func]
    fn fetch_state(cells: Gd<CellApiCore>, lobby_id: GString) -> Signal {
        let id = lobby_id.to_string();
        cell_op(&cells, "Failed to load the draft", conv_state, move |c, s| Box::pin(async move { api::fetch_state(&c, &s, &id).await }))
    }

    #[func]
    fn pick(cells: Gd<CellApiCore>, draft_id: GString, card: GString) -> Signal {
        let (id, card) = (draft_id.to_string(), card.to_string());
        cell_op(&cells, "Failed to pick", conv_state, move |c, s| Box::pin(async move { api::pick(&c, &s, &id, &card).await }))
    }

    #[func]
    fn select(cells: Gd<CellApiCore>, draft_id: GString, card: GString) -> Signal {
        let (id, card) = (draft_id.to_string(), card.to_string());
        cell_op(&cells, "Failed to select", conv_unit, move |c, s| Box::pin(async move { api::select(&c, &s, &id, &card).await }))
    }

    #[func]
    fn undo(cells: Gd<CellApiCore>, draft_id: GString) -> Signal {
        let id = draft_id.to_string();
        cell_op(&cells, "Failed to undo the pick", conv_state, move |c, s| Box::pin(async move { api::undo(&c, &s, &id).await }))
    }

    #[func]
    fn leave(cells: Gd<CellApiCore>, draft_id: GString) -> Signal {
        let id = draft_id.to_string();
        cell_op(&cells, "Failed to leave the draft", conv_unit, move |c, s| Box::pin(async move { api::leave(&c, &s, &id).await }))
    }

    /// `source` "draft" (id = draftId) o "sealed" (id = lobbyId).
    #[func]
    fn fetch_pool(cells: Gd<CellApiCore>, source: GString, id: GString) -> Signal {
        let src = if source == "sealed" { PoolSource::Sealed } else { PoolSource::Draft };
        let id = id.to_string();
        cell_op(&cells, "Failed to load pool", conv_pool, move |c, s| Box::pin(async move { api::fetch_pool(&c, &s, src, &id).await }))
    }

    #[func]
    fn fetch_editions(api_client: Gd<ApiClientCore>) -> Signal {
        crate::core::log::logger();
        let client = api_client.bind().core.clone();
        let (id, signal, slot) = slot_operation(|r: Result<Value, Box<ApiOutcome>>| result_dict(r.map(conv_json), "Failed to load sets"));
        spawn(id, slot, async move { api::editions(&client).await });
        signal
    }

    #[func]
    fn cubes(api_client: Gd<ApiClientCore>) -> Signal {
        crate::core::log::logger();
        let client = api_client.bind().core.clone();
        let (id, signal, slot) = slot_operation(|r: Result<Vec<Value>, Box<ApiOutcome>>| result_dict(r.map(conv_list), "Failed to load cubes"));
        spawn(id, slot, async move { api::cubes(&client).await });
        signal
    }

    /// Crea il deck (se `deck_id` è vuoto) e assegna il pool. Il `Signal` emette
    /// `{ok, deck_id, stage: "deck"|"claim"|"", error}`.
    #[func]
    fn save_deck(api_client: Gd<ApiClientCore>, cells: Gd<CellApiCore>, pool: VarDictionary, body: VarDictionary, deck_id: GString) -> Signal {
        crate::core::log::logger();
        let client = api_client.bind().core.clone();
        let (cell, sock) = {
            let c = cells.bind();
            (c.core.clone(), c.socket_creds())
        };
        let pool = pool_of(&pool);
        let body = variant_to_json(&body.to_variant());
        let mut progress = SaveProgress { deck_id: deck_id.to_string() };
        let (id, signal, slot) = slot_operation(|(r, deck_id): (Result<String, SaveError>, String)| {
            let mut d = VarDictionary::new();
            d.set("deck_id", deck_id.as_str());
            match r {
                Ok(_) => {
                    d.set("ok", true);
                    d.set("stage", "");
                    d.set("error", "");
                }
                Err(e) => {
                    let (stage, o) = match e {
                        SaveError::Deck(o) => ("deck", o),
                        SaveError::Claim(o) => ("claim", o),
                    };
                    d.set("ok", false);
                    d.set("stage", stage);
                    d.set("error", describe_text(&tr("Failed to save deck"), &ApiResult::from_outcome(&o)).as_str());
                }
            }
            d.to_variant()
        });
        spawn(id, slot, async move {
            let r = api::save_deck(&client, &cell, &sock, &pool, &body, &mut progress).await;
            (r, progress.deck_id)
        });
        signal
    }

    /// Pool della run (`GET /api/ranked-draft/run/cards`, gateway): `data` = `{source: "run", id,
    /// cards, art, mode, deck: {mainboard, sideboard} | null}`.
    #[func]
    fn fetch_run_pool(api_client: Gd<ApiClientCore>) -> Signal {
        crate::core::log::logger();
        let client = api_client.bind().core.clone();
        let (id, signal, slot) = slot_operation(|r: Result<RunPool, Box<ApiOutcome>>| {
            result_dict(r.map(|p| json_to_variant(&run_pool_json(&p))), "Failed to load pool")
        });
        spawn(id, slot, async move { api::fetch_run_pool(&client).await });
        signal
    }

    /// `{deck, pool, basics: {nome: copie}}` iniziali della run (deck salvato ripristinato).
    #[func]
    fn run_initial_split(pool: VarDictionary, on_side: Variant) -> VarDictionary {
        let v = variant_to_json(&pool.to_variant());
        let deck = v.get("deck").filter(|d| d.is_object()).map(|d| core::RunDeck {
            mainboard: d.get("mainboard").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).map(String::from).collect()).unwrap_or_default(),
            sideboard: d.get("sideboard").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).map(String::from).collect()).unwrap_or_default(),
        });
        let rp = RunPool { pool: pool_of(&pool), mode: v.get("mode").and_then(Value::as_str).unwrap_or_default().to_string(), deck };
        let (deck, rest, basics) = core::run_initial_split(&rp, &strings(&on_side));
        let mut b = serde_json::Map::new();
        for (name, n) in basics {
            b.insert(name, json!(n));
        }
        let mut d = VarDictionary::new();
        d.set("deck", &deck.iter().map(|c| GString::from(c.as_str())).collect::<PackedStringArray>());
        d.set("pool", &rest.iter().map(|c| GString::from(c.as_str())).collect::<PackedStringArray>());
        d.set("basics", &json_to_variant(&Value::Object(b)));
        d
    }

    /// Corpo di `PUT /api/ranked-draft/run/deck`.
    #[func]
    fn run_deck_body(pool: VarDictionary, deck: Variant, sideboard: Variant, basics: VarDictionary) -> VarDictionary {
        let p = pool_of(&pool);
        let body = core::run_deck_body(&strings(&deck), &strings(&sideboard), &basics_of(&basics), &p.art);
        json_to_variant(&body).to::<VarDictionary>()
    }

    /// Salva il deck nella run. `{ok, error, issues: Array[String]}` (issues con `deck_illegal`).
    #[func]
    fn save_run_deck(api_client: Gd<ApiClientCore>, body: VarDictionary) -> Signal {
        crate::core::log::logger();
        let client = api_client.bind().core.clone();
        let body = variant_to_json(&body.to_variant());
        let (id, signal, slot) = slot_operation(|r: Result<(), RunDeckError>| {
            let mut d = VarDictionary::new();
            let mut issues = PackedStringArray::new();
            match r {
                Ok(()) => {
                    d.set("ok", true);
                    d.set("error", "");
                }
                Err(RunDeckError::Illegal(error, list)) => {
                    d.set("ok", false);
                    d.set("error", if error.is_empty() { tr("Failed to save deck") } else { error }.as_str());
                    for i in list {
                        issues.push(i.as_str());
                    }
                }
                Err(RunDeckError::Other(o)) => {
                    d.set("ok", false);
                    d.set("error", crate::ranked::ranked_core::server_text(&o, "Failed to save deck").as_str());
                }
            }
            d.set("issues", &issues);
            d.to_variant()
        });
        spawn(id, slot, async move { api::save_run_deck(&client, &body).await });
        signal
    }
}
