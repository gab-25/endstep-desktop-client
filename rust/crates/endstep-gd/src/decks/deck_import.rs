//! `DeckImportCore`: l'import da link di `DeckImport` (la facciata `deck_import.gd` tiene le
//! proprietà iniettabili e il controllo dei nomi con `CardCatalog`).

use super::deck_text::parsed_to_dict;
use crate::net::api_client::ApiClientCore;
use crate::net::api_result::ApiResult;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::decks::deck_import::{self as core, LinkError, LinkImport};
use endstep_core::runtime::EventPayload;
use godot::classes::TranslationServer;
use godot::prelude::*;
use std::sync::{Arc, Mutex};

pub const IMPORT_FAILED: &str = "The import failed.";
pub const CAME_EMPTY: &str = "The %s deck came through empty.";
pub const UNCHECKED: &str = "Some card names could not be checked.";

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

fn to_dict(r: &LinkImport) -> VarDictionary {
    let mut d = parsed_to_dict(&r.parsed);
    let error = match &r.error {
        LinkError::None => String::new(),
        LinkError::ImportFailed => tr(IMPORT_FAILED),
        LinkError::Server(t) => t.clone(),
        LinkError::CameEmpty => tr(CAME_EMPTY).replacen("%s", &r.label, 1),
        LinkError::Network(o) => {
            let res = ApiResult::from_outcome(o);
            crate::net::api_errors::describe_text(&tr("Import"), &res)
        }
    };
    d.set("error", error.as_str());
    d.set("code", r.code.as_str());
    d.set("label", r.label.as_str());
    d
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DeckImportCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl DeckImportCore {
    /// Il `Signal` emette il dizionario di `DeckText.parse` più `error`, `code` e `label`.
    #[func]
    fn start_from_link(api: Gd<ApiClientCore>, url: GString) -> Signal {
        crate::core::log::logger();
        let client = api.bind().core.clone();
        let url = url.to_string();
        let slot: Arc<Mutex<Option<LinkImport>>> = Arc::default();
        let read = slot.clone();
        let (id, signal) = new_operation(move |_| {
            let r = read.lock().unwrap_or_else(|e| e.into_inner()).take();
            r.map(|r| to_dict(&r).to_variant()).unwrap_or_default()
        });
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let r = core::from_link(&client, &url).await;
                *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(r);
                tx.send(id, EventPayload::OperationDone(serde_json::Value::Null));
            },
            EventPayload::OperationDone(serde_json::Value::Null),
        );
        signal
    }

    #[func]
    fn import_failed() -> GString {
        GString::from(IMPORT_FAILED)
    }

    #[func]
    fn came_empty() -> GString {
        GString::from(CAME_EMPTY)
    }

    #[func]
    fn unchecked() -> GString {
        GString::from(UNCHECKED)
    }
}
