use super::card::Card;
use super::{int_of, str_of};
use super::pending_action::PendingAction;
use super::player_state::PlayerState;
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
    /// `None` senza `gameId` o senza l'array `players`, come `game_state.gd`.
    pub fn build(d: VarDictionary) -> Option<Gd<GameState>> {
        let list = d.get("players").filter(|p| p.get_type() == VariantType::ARRAY)?;
        if !d.contains_key("gameId") {
            return None;
        }
        let mut players = Array::new();
        for p in crate::convert::array_items(&list) {
            if let Ok(pd) = p.try_to::<VarDictionary>() {
                players.push(&PlayerState::build(pd));
            }
        }
        let stack = Card::build_list(d.get("stack"));
        let pending_action =
            d.get("pendingAction").and_then(|v| v.try_to::<VarDictionary>().ok()).map(PendingAction::build);
        Some(Gd::from_init_fn(|_| GameState {
            game_id: str_of(&d, "gameId"),
            phase: str_of(&d, "phase"),
            step: str_of(&d, "step"),
            turn_number: int_of(&d, "turnNumber"),
            active_player_id: str_of(&d, "activePlayerId"),
            priority_player_id: str_of(&d, "priorityPlayerId"),
            players,
            stack,
            pending_action,
            sequence_number: int_of(&d, "sequenceNumber"),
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
