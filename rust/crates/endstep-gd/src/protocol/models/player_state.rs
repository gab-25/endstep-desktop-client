use super::card::Card;
use super::{int_of, str_of};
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
        let hand = Card::build_list(d.get("hand"));
        let battlefield = Card::build_list(d.get("battlefield"));
        let graveyard = Card::build_list(d.get("graveyard"));
        let exile = Card::build_list(d.get("exile"));
        Gd::from_init_fn(|_| PlayerState {
            id: str_of(&d, "id"),
            name: str_of(&d, "name"),
            life: int_of(&d, "life"),
            library_size: int_of(&d, "librarySize"),
            hand_size: int_of(&d, "handSize"),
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
