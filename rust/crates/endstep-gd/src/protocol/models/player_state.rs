use super::card::Card;
use super::gstr;
use crate::convert::dictionary_to_json;
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Giocatore nello stato della partita (sostituisce `player_state.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct PlayerState {
    #[var]
    pub id: GString,
    #[var]
    pub name: GString,
    #[var]
    pub life: i64,
    #[var]
    pub library_size: i64,
    #[var]
    pub hand_size: i64,
    #[var]
    pub hand: Array<Gd<Card>>,
    #[var]
    pub battlefield: Array<Gd<Card>>,
    #[var]
    pub graveyard: Array<Gd<Card>>,
    #[var]
    pub exile: Array<Gd<Card>>,
    #[var]
    pub raw: VarDictionary,
}

impl PlayerState {
    pub fn build(d: VarDictionary) -> Gd<PlayerState> {
        let p = core::PlayerState::from_value(&dictionary_to_json(&d));
        let hand = Card::build_list(d.get("hand"));
        let battlefield = Card::build_list(d.get("battlefield"));
        let graveyard = Card::build_list(d.get("graveyard"));
        let exile = Card::build_list(d.get("exile"));
        Gd::from_init_fn(|_| PlayerState {
            id: gstr(&p.id),
            name: gstr(&p.name),
            life: p.life,
            library_size: p.library_size,
            hand_size: p.hand_size,
            hand,
            battlefield,
            graveyard,
            exile,
            raw: d,
        })
    }
}

#[godot_api]
impl PlayerState {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<PlayerState> {
        PlayerState::build(d)
    }
}
