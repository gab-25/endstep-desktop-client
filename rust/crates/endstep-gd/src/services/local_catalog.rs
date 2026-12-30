//! `LocalCatalogCore`: catalogo carte locale condiviso nel processo (tappa 2). Apertura e
//! aggiornamento girano nel runtime tokio; la ricerca è sincrona (scansione in memoria).
//! Stati: "absent" (mai aperto), "loading", "ready", "unavailable".

use crate::convert::array_items;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::catalog::{Catalog, CatalogDir, Filters, UpdateOutcome, convert_bulk, scryfall_format, update};
use endstep_core::net::http::ReqwestTransport;
use endstep_core::runtime::{EventPayload, EventSender, SystemClock, TargetId};
use godot::prelude::*;
use serde_json::Value;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};

struct Shared {
    state: &'static str,
    catalog: Option<Arc<Catalog>>,
    running: bool,
    waiters: Vec<TargetId>,
    /// Cresce a ogni `reset`: un'apertura partita prima non tocca più lo stato.
    generation: u64,
}

fn shared() -> MutexGuard<'static, Shared> {
    static S: OnceLock<Mutex<Shared>> = OnceLock::new();
    S.get_or_init(|| {
        Mutex::new(Shared { state: "absent", catalog: None, running: false, waiters: Vec::new(), generation: 0 })
    })
    .lock()
    .unwrap_or_else(|e| e.into_inner())
}

fn set_catalog(generation: u64, catalog: Catalog) {
    let mut s = shared();
    if s.generation == generation {
        s.catalog = Some(Arc::new(catalog));
        s.state = "ready";
    }
}

fn load(dir: &CatalogDir) -> Option<Catalog> {
    let path = dir.cards_path();
    match Catalog::load(&path) {
        Ok(c) => Some(c),
        Err(e) => {
            if path.exists() {
                endstep_core::log::warn("catalogo locale non leggibile", Some(&serde_json::json!({"error": format!("{e:?}")})));
            }
            None
        }
    }
}

/// Apertura (e, se `online`, aggiornamento) nel runtime. Restituisce lo stato finale.
async fn open(dir: CatalogDir, online: bool, generation: u64) {
    let have = shared().catalog.is_some();
    let mut have = have;
    if !have && let Some(c) = load(&dir) {
        set_catalog(generation, c);
        have = true;
    }
    if online {
        let transport = ReqwestTransport::default();
        match update(&dir, &transport, &SystemClock::default(), have).await {
            UpdateOutcome::Updated => {
                if let Some(c) = load(&dir) {
                    set_catalog(generation, c);
                }
            }
            UpdateOutcome::Failed(why) => {
                endstep_core::log::warn("aggiornamento del catalogo locale non riuscito", Some(&serde_json::json!({"error": why})));
            }
            UpdateOutcome::UpToDate | UpdateOutcome::Skipped => {}
        }
    }
}

/// Fine dell'apertura: gira su un worker tokio, quindi usa il mittente preso sul thread
/// principale (`with_runtime` da qui potrebbe ricreare il runtime durante l'uscita).
fn finish(generation: u64, tx: &EventSender) {
    let (waiters, state) = {
        let mut s = shared();
        if s.generation == generation && s.catalog.is_none() {
            s.state = "unavailable";
        }
        s.running = false;
        (std::mem::take(&mut s.waiters), s.state)
    };
    for id in waiters {
        tx.send(id, EventPayload::OperationDone(Value::String(state.to_string())));
    }
}

fn to_strings(v: Option<Variant>) -> Vec<String> {
    v.map(|v| array_items(&v).iter().map(|x| x.to_string()).collect()).unwrap_or_default()
}

fn to_str(v: Option<Variant>) -> String {
    v.map(|v| v.to_string()).unwrap_or_default()
}

fn filters_of(filters: &VarDictionary) -> Filters {
    let costs = filters
        .get("costs")
        .map(|v| array_items(&v).iter().filter_map(|x| x.try_to::<i64>().ok()).map(|n| n.clamp(0, 7) as u8).collect())
        .unwrap_or_default();
    Filters {
        name: to_str(filters.get("name")),
        colors: to_strings(filters.get("colors")),
        kind: to_str(filters.get("kind")),
        costs,
        text: to_str(filters.get("text")),
        format: to_str(filters.get("format")),
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct LocalCatalogCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl LocalCatalogCore {
    #[func]
    fn state() -> GString {
        GString::from(shared().state)
    }

    /// Apre il catalogo in `dir` (percorso assoluto). Il `Signal` emette lo stato finale. Una
    /// chiamata mentre un'apertura è in corso aspetta quella, senza un secondo scaricamento.
    #[func]
    fn start_open(dir: GString, online: bool) -> Signal {
        crate::core::log::logger();
        let (id, signal) = new_operation(|payload| match payload {
            EventPayload::OperationDone(Value::String(s)) => GString::from(s.as_str()).to_variant(),
            _ => GString::from("unavailable").to_variant(),
        });
        let generation = {
            let mut s = shared();
            s.waiters.push(id);
            if s.running {
                return signal;
            }
            s.running = true;
            if s.state != "ready" {
                s.state = "loading";
            }
            s.generation
        };
        let dir = CatalogDir { dir: PathBuf::from(dir.to_string()) };
        with_runtime(|rt| {
            let tx = rt.sender();
            rt.spawn(async move {
                use futures_util::FutureExt;
                if std::panic::AssertUnwindSafe(open(dir, online, generation)).catch_unwind().await.is_err() {
                    endstep_core::log::error("panic nell'apertura del catalogo locale", None);
                }
                finish(generation, &tx);
            })
        });
        signal
    }

    /// `filters`: `{name, colors, kind, costs, text, format}` (tutti facoltativi). Risposta
    /// `{names: PackedStringArray, total: int}`; vuota se il catalogo non è pronto.
    #[func]
    fn search(filters: VarDictionary) -> VarDictionary {
        let f = filters_of(&filters);
        let catalog = shared().catalog.clone();
        let r = catalog.map(|c| c.search(&f)).unwrap_or_default();
        let names: PackedStringArray = r.names.iter().map(|n| GString::from(n.as_str())).collect();
        let mut d = VarDictionary::new();
        d.set("names", &names.to_variant());
        d.set("total", r.total as i64);
        d
    }

    /// true se i filtri chiedono una ricerca (il formato da solo non basta).
    #[func]
    fn filters_active(filters: VarDictionary) -> bool {
        filters_of(&filters).is_active()
    }

    #[func]
    fn scryfall_format(format_id: GString) -> GString {
        GString::from(scryfall_format(&format_id.to_string()).unwrap_or(""))
    }

    /// Converte un bulk di Scryfall nel file compatto: carte tenute, -1 su errore.
    #[func]
    fn convert_bulk(src: GString, dest: GString) -> i64 {
        convert_bulk(&PathBuf::from(src.to_string()), &PathBuf::from(dest.to_string())).map(|n| n as i64).unwrap_or(-1)
    }

    /// Dimentica catalogo e stato (test).
    #[func]
    fn reset() {
        let mut s = shared();
        s.generation += 1;
        s.catalog = None;
        s.state = "absent";
    }
}
