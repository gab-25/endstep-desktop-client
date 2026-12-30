//! Modelli esposti a Godot con gli stessi nomi e le stesse proprietà delle classi GDScript che
//! sostituiscono. Ogni `from_dict` costruisce istanze nuove: il core non tiene riferimenti agli
//! oggetti consegnati a Godot.

pub mod card;
pub mod deck;
pub mod deck_card;
pub mod seat_info;
pub mod game_state;
pub mod match_listing;
pub mod pending_action;
pub mod player_state;
pub mod table_info;

use godot::prelude::*;

pub fn gstr(s: &str) -> GString {
    GString::from(s)
}

pub fn gstrings(list: &[String]) -> Array<GString> {
    list.iter().map(|s| GString::from(s.as_str())).collect()
}

pub fn strings(list: &Array<GString>) -> Vec<String> {
    list.iter_shared().map(|s| s.to_string()).collect()
}

/// Letture dirette da un `Dictionary` (senza convertire in JSON), con le regole di `Card.to_int`
/// e `Card.to_str`: per gli stati di partita, che arrivano a ogni delta, la conversione dell'intero
/// albero costava 15 volte la vecchia versione GDScript.
pub fn field(d: &VarDictionary, key: &str) -> Variant {
    d.get(key).unwrap_or_default()
}

pub fn int_of(d: &VarDictionary, key: &str) -> i64 {
    card::variant_to_int(&field(d, key), 0)
}

pub fn str_of(d: &VarDictionary, key: &str) -> GString {
    card::variant_to_str(&field(d, key))
}

/// `d.get(key) == true`: solo il booleano vero.
pub fn true_of(d: &VarDictionary, key: &str) -> bool {
    let v = field(d, key);
    v.get_type() == VariantType::BOOL && v.to::<bool>()
}
