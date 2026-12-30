use super::card::Card;
use super::gstr;
use super::pending_action::PendingAction;
use super::player_state::PlayerState;
use crate::convert::dictionary_to_json;
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Stato completo di una partita (sostituisce `game_state.gd`). Gli oggetti annidati tengono
/// gli stessi dizionari dello stato (`raw`), come prima.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct GameState {
    #[var]
    pub game_id: GString,
    #[var]
    pub phase: GString,
    #[var]
    pub step: GString,
    #[var]
    pub turn_number: i64,
    #[var]
    pub active_player_id: GString,
    #[var]
    pub priority_player_id: GString,
    #[var]
    pub players: Array<Gd<PlayerState>>,
    #[var]
    pub stack: Array<Gd<Card>>,
    #[var]
    pub pending_action: Option<Gd<PendingAction>>,
    #[var]
    pub sequence_number: i64,
    #[var]
    pub raw: VarDictionary,
}

impl GameState {
    pub fn build(d: VarDictionary) -> Option<Gd<GameState>> {
        let g = core::GameState::from_value(&dictionary_to_json(&d))?;
        let mut players = Array::new();
        if let Some(list) = d.get("players").and_then(|v| v.try_to::<VarArray>().ok()) {
            for p in list.iter_shared() {
                if let Ok(pd) = p.try_to::<VarDictionary>() {
                    players.push(&PlayerState::build(pd));
                }
            }
        }
        let stack = Card::build_list(d.get("stack"));
        let pending_action =
            d.get("pendingAction").and_then(|v| v.try_to::<VarDictionary>().ok()).map(PendingAction::build);
        Some(Gd::from_init_fn(|_| GameState {
            game_id: gstr(&g.game_id),
            phase: gstr(&g.phase),
            step: gstr(&g.step),
            turn_number: g.turn_number,
            active_player_id: gstr(&g.active_player_id),
            priority_player_id: gstr(&g.priority_player_id),
            players,
            stack,
            pending_action,
            sequence_number: g.sequence_number,
            raw: d,
        }))
    }
}

#[godot_api]
impl GameState {
    /// `null` senza `gameId` o senza l'array `players`.
    #[func]
    fn from_dict(d: VarDictionary) -> Option<Gd<GameState>> {
        GameState::build(d)
    }
}
