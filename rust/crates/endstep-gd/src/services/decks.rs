//! `DecksCore`: regole pure dell'autoload `Decks` (che resta GDScript per code, eliminazioni con
//! annulla, chiusura e segnali).

use crate::convert::{array_items, json_to_dictionary, variant_to_json};
use crate::protocol::models::deck::Deck;
use endstep_core::services::decks as core;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DecksCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl DecksCore {
    /// Campi del `PUT`: `formatId` e `companion` sempre presenti (null se vuoti), niente `folderId`.
    #[func]
    fn put_fields(deck: Gd<Deck>) -> VarDictionary {
        json_to_dictionary(&core::put_fields(&deck.bind().to_core().to_payload()))
    }

    /// Solo i campi cambiati rispetto a `base` (tutti se vuoto); `format` e `formatId` insieme.
    #[func]
    fn diff(base: VarDictionary, want: VarDictionary) -> VarDictionary {
        json_to_dictionary(&core::diff(&variant_to_json(&base.to_variant()), &variant_to_json(&want.to_variant())))
    }

    #[func]
    fn copy_name(deck_name: GString, taken: Variant) -> GString {
        let taken: Vec<String> = array_items(&taken).iter().map(|t| t.to_string()).collect();
        GString::from(core::copy_name(&deck_name.to_string(), &taken).as_str())
    }

    #[func]
    fn folder(f: VarDictionary) -> VarDictionary {
        json_to_dictionary(&core::folder(&variant_to_json(&f.to_variant())))
    }

    /// `{id: true}` della cartella e delle sue discendenti.
    #[func]
    fn subtree(folders: Variant, id: GString) -> VarDictionary {
        let list: Vec<serde_json::Value> = array_items(&folders).iter().map(variant_to_json).collect();
        let mut out = VarDictionary::new();
        for f in core::subtree(&list, &id.to_string()) {
            out.set(f.as_str(), true);
        }
        out
    }

    /// Nuovo ordine dell'elenco come indici dei deck attuali.
    #[func]
    fn reorder_slots(ids: Variant, ordered: Variant) -> PackedInt64Array {
        let ids: Vec<String> = array_items(&ids).iter().map(|v| v.to_string()).collect();
        let ordered: Vec<String> = array_items(&ordered).iter().map(|v| v.to_string()).collect();
        core::reorder_slots(&ids, &ordered).into_iter().map(|i| i as i64).collect()
    }

    #[func]
    fn put_field_names() -> VarArray {
        core::PUT_FIELDS.iter().map(|s| s.to_variant()).collect()
    }
}
