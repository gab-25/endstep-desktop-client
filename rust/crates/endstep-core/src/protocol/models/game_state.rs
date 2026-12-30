use super::card::Card;
use super::pending_action::PendingAction;
use super::player_state::PlayerState;
use crate::protocol::values::{field, int_field, str_field, to_str};
use serde_json::Value;

/// Stato completo di una partita (GAME_STATE). Gli id dei giocatori sono stringhe.
#[derive(Debug, Clone, PartialEq)]
pub struct GameState {
    pub game_id: String,
    pub phase: String,
    pub step: String,
    pub turn_number: i64,
    pub active_player_id: String,
    pub priority_player_id: String,
    pub players: Vec<PlayerState>,
    pub stack: Vec<Card>,
    pub pending_action: Option<PendingAction>,
    pub sequence_number: i64,
    pub raw: Value,
}

impl GameState {
    /// `None` senza `gameId` o senza l'array `players`.
    pub fn from_value(d: &Value) -> Option<GameState> {
        let players = field(d, "players").as_array()?;
        let game_id = d.get("gameId")?;
        let pending = field(d, "pendingAction");
        Some(GameState {
            raw: d.clone(),
            game_id: to_str(game_id),
            phase: str_field(d, "phase"),
            step: str_field(d, "step"),
            turn_number: int_field(d, "turnNumber"),
            active_player_id: str_field(d, "activePlayerId"),
            priority_player_id: str_field(d, "priorityPlayerId"),
            players: players.iter().filter(|p| p.is_object()).map(PlayerState::from_value).collect(),
            stack: Card::list_from(field(d, "stack")),
            pending_action: pending.is_object().then(|| PendingAction::from_value(pending)),
            sequence_number: int_field(d, "sequenceNumber"),
        })
    }
}
