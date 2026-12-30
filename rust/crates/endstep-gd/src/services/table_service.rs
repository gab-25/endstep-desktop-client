//! `TableServiceCore`: regole pure di `TableService` (che resta GDScript per richieste, chat,
//! socket e segnali, e perché i test lo estendono con dei fake).

use crate::convert::{json_to_variant, variant_to_json};
use endstep_core::services::table_service as core;
use godot::classes::TranslationServer;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct TableServiceCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl TableServiceCore {
    #[func]
    fn default_name(kind: GString, username: GString) -> GString {
        GString::from(core::default_name(&kind.to_string(), &username.to_string()).as_str())
    }

    #[func]
    fn normalize_code(text: GString) -> GString {
        GString::from(core::normalize_code(&text.to_string()).as_str())
    }

    #[func]
    fn warning(p: VarDictionary) -> GString {
        GString::from(core::warning(&variant_to_json(&p.to_variant())).as_str())
    }

    /// Messaggio tradotto per un aggiornamento del tavolo non riuscito.
    #[func]
    fn update_error(changes: VarDictionary) -> GString {
        TranslationServer::singleton().translate(core::update_error(&variant_to_json(&changes.to_variant()))).to_string().as_str().into()
    }

    #[func]
    fn uses_bot_seats(config: VarDictionary) -> bool {
        core::uses_bot_seats(&variant_to_json(&config.to_variant()))
    }

    #[func]
    fn is_ffa_pod(config: VarDictionary) -> bool {
        core::is_ffa_pod(&variant_to_json(&config.to_variant()))
    }

    #[func]
    fn bot_seats_body(config: VarDictionary) -> VarArray {
        json_to_variant(&core::bot_seats_body(&variant_to_json(&config.to_variant()))).to()
    }
}
