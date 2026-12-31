//! `DecksCore`: regole pure dell'autoload `Decks` (che resta GDScript per code, eliminazioni con
//! annulla, chiusura e segnali).

use crate::convert::{array_items, json_to_dictionary, variant_to_json};
use crate::protocol::models::deck::Deck;
use endstep_core::services::cubes;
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

    // --- cube (fase 4, progetto C) ---

    /// Cube del server come deck del client (`format:"cube"`, carte `{name, quantity}`).
    #[func]
    fn cube_to_deck(v: VarDictionary) -> VarDictionary {
        json_to_dictionary(&cubes::cube_to_deck(&variant_to_json(&v.to_variant())))
    }

    /// Campi del `PATCH` di un cube (nome, carte `{name, count}`, provenienza se c'è).
    #[func]
    fn cube_fields(deck: Gd<Deck>) -> VarDictionary {
        let d = deck.bind();
        let mut payload = d.to_core().to_payload();
        let raw = variant_to_json(&d.raw.to_variant());
        for k in ["description", "source", "cubecobraId"] {
            if let Some(x) = raw.get(k) {
                payload[k] = x.clone();
            }
        }
        json_to_dictionary(&cubes::cube_fields(&payload))
    }

    #[func]
    fn diff_fields(base: VarDictionary, want: VarDictionary, fields: Variant) -> VarDictionary {
        let names: Vec<String> = array_items(&fields).iter().map(|v| v.to_string()).collect();
        let refs: Vec<&str> = names.iter().map(String::as_str).collect();
        json_to_dictionary(&cubes::diff_fields(&variant_to_json(&base.to_variant()), &variant_to_json(&want.to_variant()), &refs))
    }

    #[func]
    fn cube_field_names() -> VarArray {
        cubes::CUBE_FIELDS.iter().map(|s| s.to_variant()).collect()
    }

    /// Corpo di "New cube"; `folder_id` "" = senza cartella.
    #[func]
    fn new_cube_body(folder_id: GString) -> VarDictionary {
        let f = folder_id.to_string();
        json_to_dictionary(&cubes::new_cube_body((!f.is_empty()).then_some(f.as_str())))
    }

    /// Id di Cube Cobra da un indirizzo o dall'id nudo; "" se non si riconosce.
    #[func]
    fn cubecobra_id(text: GString) -> GString {
        GString::from(cubes::cubecobra_id(&text.to_string()).unwrap_or_default().as_str())
    }

    #[func]
    fn import_body(id: GString) -> VarDictionary {
        json_to_dictionary(&cubes::import_body(&id.to_string()))
    }

    /// [testo "N cards · …", id di Cube Cobra o ""].
    #[func]
    fn cube_meta(count: i64, source: GString, id: GString) -> VarArray {
        let (t, i) = cubes::cube_meta(count, &source.to_string(), &id.to_string());
        let mut out = VarArray::new();
        out.push(&GString::from(t.as_str()).to_variant());
        out.push(&GString::from(i.as_str()).to_variant());
        out
    }

    #[func]
    fn put_field_names() -> VarArray {
        core::PUT_FIELDS.iter().map(|s| s.to_variant()).collect()
    }
}
