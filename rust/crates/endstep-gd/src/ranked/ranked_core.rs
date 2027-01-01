//! `RankedCore`: regole della pagina Limited e chiamate del draft classificato per l'autoload
//! `RankedDraft`. L'hub è un `Dictionary` con le chiavi JSON del server. Gli errori mostrano il
//! testo del server o quello del sito (`R(e).error ?? "Could not …"`), come la pagina del sito.

use crate::convert::{json_to_variant, variant_to_json};
use crate::limited::limited_core::{slot_operation, spawn};
use crate::net::api_client::ApiClientCore;
use endstep_core::net::api_client::ApiOutcome;
use endstep_core::net::client::Client;
use endstep_core::ranked::{self as core, api};
use godot::classes::TranslationServer;
use godot::prelude::*;
use serde_json::Value;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

/// Testo del server (`error`) se c'è, altrimenti `fallback` tradotto.
pub(crate) fn server_text(o: &ApiOutcome, fallback: &str) -> String {
    match o.data.get("error").and_then(Value::as_str) {
        Some(t) if !t.trim().is_empty() => t.to_string(),
        _ => tr(fallback),
    }
}

fn json(v: &VarDictionary) -> Value {
    variant_to_json(&v.to_variant())
}

fn dict(v: &Value) -> VarDictionary {
    match json_to_variant(v).try_to::<VarDictionary>() {
        Ok(d) => d,
        Err(_) => VarDictionary::new(),
    }
}

/// `{ok, status, error, data}`; su errore `data` è il corpo del server (quindi `data.code`).
fn result_dict(r: Result<Value, Box<ApiOutcome>>, fallback: &str) -> Variant {
    let mut d = VarDictionary::new();
    match r {
        Ok(data) => {
            d.set("ok", true);
            d.set("status", 200);
            d.set("error", "");
            d.set("data", &json_to_variant(&data));
        }
        Err(o) => {
            d.set("ok", false);
            d.set("status", o.status);
            d.set("error", server_text(&o, fallback).as_str());
            d.set("data", &json_to_variant(&o.data));
        }
    }
    d.to_variant()
}

type Fut = Pin<Box<dyn Future<Output = Result<Value, Box<ApiOutcome>>> + Send>>;

fn op(api_client: &Gd<ApiClientCore>, fallback: &'static str, f: impl FnOnce(Arc<Client>) -> Fut + Send + 'static) -> Signal {
    crate::core::log::logger();
    let client = api_client.bind().core.clone();
    let (id, signal, slot) = slot_operation(move |r: Result<Value, Box<ApiOutcome>>| result_dict(r, fallback));
    spawn(id, slot, async move { f(client).await });
    signal
}

fn unit(r: Result<(), Box<ApiOutcome>>) -> Result<Value, Box<ApiOutcome>> {
    r.map(|_| Value::Null)
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct RankedCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl RankedCore {
    /// "offer" | "pod" | "settling" | "drafting" | "building" | "playing" | "looking" | "ready".
    #[func]
    fn page_state(hub: VarDictionary) -> GString {
        core::page_state(&json(&hub)).into()
    }

    /// "run" | "closed" | "empty" | "products".
    #[func]
    fn page_view(hub: VarDictionary) -> GString {
        core::page_view(&json(&hub)).into()
    }

    #[func]
    fn poll_seconds(hub: VarDictionary) -> i64 {
        core::poll_seconds(&json(&hub))
    }

    /// `{title, error, settings}` o `{}` se si entra.
    #[func]
    fn entry_notice(hub: VarDictionary) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some(n) = core::entry_notice(&json(&hub)) {
            d.set("title", tr(n.title).as_str());
            d.set("error", n.error.as_str());
            d.set("settings", n.settings);
        }
        d
    }

    #[func]
    fn leave_text(run: VarDictionary) -> GString {
        GString::from(core::leave_text(&json(&run)).as_str())
    }

    /// `{index, match_id, db_id}` del primo slot `matched`, o `{}`.
    #[func]
    fn live_slot(run: VarDictionary) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some((i, m, db)) = core::live_slot(&json(&run)) {
            d.set("index", i as i64);
            d.set("match_id", m.as_str());
            d.set("db_id", db.as_str());
        }
        d
    }

    /// `{won, lost, drawn}`.
    #[func]
    fn record(run: VarDictionary) -> VarDictionary {
        let (w, l, dr) = core::record(&json(&run));
        let mut d = VarDictionary::new();
        d.set("won", w);
        d.set("lost", l);
        d.set("drawn", dr);
        d
    }

    /// Hub nuovo con la run di una risposta `{run}` applicata.
    #[func]
    fn apply_run(hub: VarDictionary, run: VarDictionary) -> VarDictionary {
        let mut h = json(&hub);
        core::apply_run(&mut h, json(&run));
        dict(&h)
    }

    /// Millisecondi fino a `iso` (int, negativo se passato) o null.
    #[func]
    fn ms_until(iso: GString, now_ms: i64) -> Variant {
        core::ms_until(&iso.to_string(), now_ms).map(|v| v.to_variant()).unwrap_or_default()
    }

    /// Il `readyCheck` aperto (non confermato e non scaduto) o `{}`.
    #[func]
    fn open_ready_check(hub: VarDictionary, now_ms: i64) -> VarDictionary {
        core::open_ready_check(&json(&hub), now_ms).map(|v| dict(&v)).unwrap_or_default()
    }

    #[func]
    fn hub(api_client: Gd<ApiClientCore>) -> Signal {
        op(&api_client, "Ranked could not be read.", |c| Box::pin(async move { api::hub(&c).await }))
    }

    #[func]
    fn start_sealed(api_client: Gd<ApiClientCore>, product_id: GString) -> Signal {
        let p = product_id.to_string();
        op(&api_client, "Could not enter that run.", move |c| Box::pin(async move { api::start_sealed(&c, &p).await }))
    }

    #[func]
    fn join_pod(api_client: Gd<ApiClientCore>, product_id: GString) -> Signal {
        let p = product_id.to_string();
        op(&api_client, "Could not join the pod.", move |c| Box::pin(async move { unit(api::join_pod(&c, &p).await) }))
    }

    #[func]
    fn leave_pod(api_client: Gd<ApiClientCore>) -> Signal {
        op(&api_client, "Could not leave the pod queue.", |c| Box::pin(async move { unit(api::leave_pod(&c).await) }))
    }

    #[func]
    fn confirm(api_client: Gd<ApiClientCore>) -> Signal {
        op(&api_client, "Could not confirm. Try again.", |c| Box::pin(async move { unit(api::confirm(&c).await) }))
    }

    /// `rating_range`: null (il più vicino per primo) o un intero.
    #[func]
    fn find_match(api_client: Gd<ApiClientCore>, rating_range: Variant) -> Signal {
        let range = rating_range
            .try_to::<i64>()
            .ok()
            .or_else(|| rating_range.try_to::<f64>().ok().filter(|f| f.is_finite()).map(|f| f.round() as i64));
        op(&api_client, "Could not join the queue.", move |c| Box::pin(async move { api::find_match(&c, range).await }))
    }

    #[func]
    fn stop_looking(api_client: Gd<ApiClientCore>) -> Signal {
        op(&api_client, "Could not leave the queue.", |c| Box::pin(async move { api::stop_looking(&c).await }))
    }

    #[func]
    fn leave_run(api_client: Gd<ApiClientCore>) -> Signal {
        op(&api_client, "Could not leave the run.", |c| Box::pin(async move { api::leave_run(&c).await }))
    }

    #[func]
    fn product_cards(api_client: Gd<ApiClientCore>, product_id: GString) -> Signal {
        let p = product_id.to_string();
        op(&api_client, "Failed to load cards", move |c| Box::pin(async move { api::product_cards(&c, &p).await }))
    }

    /// `data` = id della partita attiva con quel `dbId` ("" se nessuna).
    #[func]
    fn match_id_for(api_client: Gd<ApiClientCore>, db_id: GString) -> Signal {
        let db = db_id.to_string();
        op(&api_client, "Failed to load matches", move |c| {
            Box::pin(async move { api::match_id_for(&c, &db).await.map(Value::String) })
        })
    }
}
