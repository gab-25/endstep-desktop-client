use super::{gstr, gstrings};
use crate::convert::dictionary_to_json;
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Partita in un elenco (sostituisce `match_listing.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct MatchListing {
    #[var]
    pub match_id: GString,
    #[var]
    pub players: Array<GString>,
    #[var]
    pub format_label: GString,
    #[var]
    pub game_number: i64,
    #[var]
    pub score: GString,
    #[var]
    pub stakes: GString,
    #[var]
    pub watchable: bool,
    #[var]
    pub spectator_count: i64,
    #[var]
    pub raw: VarDictionary,
}

#[godot_api]
impl MatchListing {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<MatchListing> {
        let m = core::MatchListing::from_value(&dictionary_to_json(&d));
        Gd::from_init_fn(|_| MatchListing {
            match_id: gstr(&m.match_id),
            players: gstrings(&m.players),
            format_label: gstr(&m.format_label),
            game_number: m.game_number,
            score: gstr(&m.score),
            stakes: gstr(&m.stakes),
            watchable: m.watchable,
            spectator_count: m.spectator_count,
            raw: d,
        })
    }
}
