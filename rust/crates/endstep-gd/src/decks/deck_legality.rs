//! `DeckLegalityCore`: corpo, verdetti, cache e richiesta di `DeckLegality` (la facciata
//! `deck_legality.gd` resta un nodo con il timer del ritardo e l'ordine delle richieste).

use crate::convert::{dictionary_to_json, json_to_dictionary, json_to_variant};
use crate::net::api_client::ApiClientCore;
use crate::protocol::models::deck::Deck;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::decks::deck_legality::{self as core, Cache, LegalityResult, Request};
use endstep_core::runtime::EventPayload;
use godot::classes::TranslationServer;
use godot::prelude::*;
use std::cell::RefCell;

pub const CHECK_ERROR: &str = "Legality could not be checked.";

thread_local! {
    /// Condivisa tra le istanze, come la cache `deckLegality` del sito (solo thread principale).
    static CACHE: RefCell<Cache<VarDictionary>> = RefCell::new(Cache::default());
}

/// Svuota la cache prima che il motore si spenga (contiene `Dictionary` di Godot).
pub fn release_godot_objects() {
    CACHE.with(|c| c.borrow_mut().clear());
}

fn result_dict(r: &LegalityResult) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("format", r.format.as_str());
    d.set("legal", &r.legal.map(|b| b.to_variant()).unwrap_or_default());
    let issues: VarArray = r.issues.iter().map(json_to_variant).collect();
    d.set("issues", &issues.to_variant());
    d.set("by_format", &json_to_dictionary(&serde_json::Value::Object(r.by_format.clone())).to_variant());
    let error = if r.check_error { TranslationServer::singleton().translate(CHECK_ERROR).to_string() } else { r.error.clone() };
    d.set("error", error.as_str());
    d
}

fn request_from(d: &VarDictionary) -> Request {
    let v = dictionary_to_json(d);
    Request {
        key: v.get("key").and_then(|k| k.as_str()).unwrap_or("").into(),
        format: v.get("format").and_then(|k| k.as_str()).unwrap_or("").into(),
        body: v.get("body").cloned().unwrap_or_default(),
        empty: v.get("empty").and_then(|e| e.as_bool()).unwrap_or(false),
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DeckLegalityCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl DeckLegalityCore {
    #[func]
    fn own_format(deck: Gd<Deck>) -> GString {
        GString::from(core::own_format(&deck.bind().to_core()).as_str())
    }

    /// `{key, format, body, empty}` della richiesta per `deck`, fotografata adesso.
    #[func]
    fn request_for(deck: Gd<Deck>, format_id: GString) -> VarDictionary {
        let r = core::request_for(&deck.bind().to_core(), &format_id.to_string());
        let mut d = VarDictionary::new();
        d.set("key", r.key.as_str());
        d.set("format", r.format.as_str());
        d.set("body", &json_to_variant(&r.body));
        d.set("empty", r.empty);
        d
    }

    /// Verdetto "non controllato" di un deck vuoto.
    #[func]
    fn empty_result(format: GString) -> VarDictionary {
        result_dict(&LegalityResult { format: format.to_string(), ..Default::default() })
    }

    /// Verdetto di errore ("Legality could not be checked.").
    #[func]
    fn error_result(format: GString) -> VarDictionary {
        result_dict(&LegalityResult { format: format.to_string(), check_error: true, ..Default::default() })
    }

    #[func]
    fn cached(key: GString, now: f64) -> VarDictionary {
        CACHE.with(|c| c.borrow().get(&key.to_string(), now)).unwrap_or_default()
    }

    #[func]
    fn cache_put(key: GString, result: VarDictionary, now: f64) {
        CACHE.with(|c| c.borrow_mut().put(&key.to_string(), result, now));
    }

    #[func]
    fn clear_cache() {
        CACHE.with(|c| c.borrow_mut().clear());
    }

    #[func]
    fn cache_size() -> i64 {
        CACHE.with(|c| c.borrow().len() as i64)
    }

    /// Il `Signal` emette il verdetto (`{format, legal, issues, by_format, error}`).
    #[func]
    fn start_validate(api: Gd<ApiClientCore>, req: VarDictionary) -> Signal {
        crate::core::log::logger();
        let client = api.bind().core.clone();
        let req = request_from(&req);
        let own = req.format.clone();
        let (id, signal) = new_operation(move |payload| {
            let by = match payload {
                EventPayload::OperationDone(v) if !v.is_null() => Some(v),
                _ => None,
            };
            result_dict(&core::to_result(&own, by.as_ref())).to_variant()
        });
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let by = core::validate(&client, &req).await;
                tx.send(id, EventPayload::OperationDone(by.unwrap_or_default()));
            },
            EventPayload::OperationDone(serde_json::Value::Null),
        );
        signal
    }

    #[func]
    fn site_formats() -> VarArray {
        core::SITE_FORMATS.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn check_error() -> GString {
        GString::from(CHECK_ERROR)
    }
}
