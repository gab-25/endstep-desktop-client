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
