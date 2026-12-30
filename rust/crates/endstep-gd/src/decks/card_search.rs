//! `CardSearchCore`: richieste, filtro per colore e cache delle stampe di `CardSearch` (la
//! facciata `card_search.gd` resta un nodo con i ritardi e l'attesa dei dati di `CardCatalog`).

use crate::convert::{array_items, json_to_variant, variant_to_json};
use crate::net::api_client::ApiClientCore;
use crate::net::api_errors::describe_text;
use crate::net::api_result::ApiResult;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::decks::card_search::{self as core, Printings};
use endstep_core::net::api_client::ApiOutcome;
use endstep_core::runtime::EventPayload;
use godot::classes::TranslationServer;
use godot::prelude::*;
use std::sync::{Arc, Mutex, OnceLock};

fn printings() -> &'static Printings {
    static P: OnceLock<Printings> = OnceLock::new();
    P.get_or_init(Printings::default)
}

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

fn error_text(what: &str, o: &ApiOutcome) -> String {
    describe_text(&tr(what), &ApiResult::from_outcome(o))
}

/// Operazione il cui risultato lo prepara il task (in `slot`) e lo converte `map` sul thread
/// principale.
fn slot_operation<T: Send + 'static>(
    map: impl FnOnce(T) -> Variant + 'static,
) -> (endstep_core::runtime::TargetId, Signal, Arc<Mutex<Option<T>>>) {
    let slot: Arc<Mutex<Option<T>>> = Arc::new(Mutex::new(None));
    let read = slot.clone();
    let (id, signal) = new_operation(move |_| {
        let v = read.lock().unwrap_or_else(|e| e.into_inner()).take();
        v.map(map).unwrap_or_default()
    });
    (id, signal, slot)
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct CardSearchCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl CardSearchCore {
    /// Il `Signal` emette `{names: Array | null, error: String}`.
    #[func]
    fn start_fetch_names(api: Gd<ApiClientCore>, q: GString) -> Signal {
        crate::core::log::logger();
        let client = api.bind().core.clone();
        let q = q.to_string();
        let (id, signal, slot) = slot_operation(|r: Result<Vec<String>, Box<ApiOutcome>>| {
            let mut d = VarDictionary::new();
            match r {
                Ok(names) => {
                    let list: VarArray = names.iter().map(|n| n.to_variant()).collect();
                    d.set("names", &list.to_variant());
                    d.set("error", "");
                }
                Err(o) => {
                    d.set("names", &Variant::nil());
                    d.set("error", error_text("Search", &o).as_str());
                }
            }
            d.to_variant()
        });
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let r = core::fetch_names(&client, &q).await;
                *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(r);
                tx.send(id, EventPayload::OperationDone(serde_json::Value::Null));
            },
            EventPayload::OperationDone(serde_json::Value::Null),
        );
        signal
    }

    /// true se la carta ha almeno uno dei colori del filtro; "C" = incolore. Senza dati false.
    #[func]
    fn matches_colors(info: VarDictionary, colors: Variant) -> bool {
        let colors: Vec<String> = array_items(&colors).iter().map(|c| c.to_string()).collect();
        core::matches_colors(&variant_to_json(&info.to_variant()), &colors)
    }

    #[func]
    fn clear_cache() {
        printings().clear();
    }

    /// Stampe in cache, `null` se non ancora chieste.
    #[func]
    fn cached_printings(name: GString) -> Variant {
        printings()
            .items(&name.to_string())
            .map(|items| items.iter().map(json_to_variant).collect::<VarArray>().to_variant())
            .unwrap_or_default()
    }

    #[func]
    fn has_more_printings(name: GString) -> bool {
        printings().has_more(&name.to_string())
    }

    #[func]
    fn printings_page(name: GString) -> i64 {
        printings().page(&name.to_string())
    }

    /// Il `Signal` emette `{ok: bool, error: String}`.
    #[func]
    fn start_load_page(api: Gd<ApiClientCore>, name: GString, page: i64) -> Signal {
        crate::core::log::logger();
        let client = api.bind().core.clone();
        let name = name.to_string();
        let (id, signal, slot) = slot_operation(|r: Result<(), Box<ApiOutcome>>| {
            let mut d = VarDictionary::new();
            d.set("ok", r.is_ok());
            d.set("error", r.err().map(|o| error_text("Printings", &o)).unwrap_or_default().as_str());
            d.to_variant()
        });
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let r = printings().load_page(&client, &name, page).await;
                *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(r);
                tx.send(id, EventPayload::OperationDone(serde_json::Value::Null));
            },
            EventPayload::OperationDone(serde_json::Value::Null),
        );
        signal
    }

    #[func]
    fn search_error() -> GString {
        GString::from(core::SEARCH_ERROR)
    }
}
