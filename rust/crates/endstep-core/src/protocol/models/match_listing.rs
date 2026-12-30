use crate::protocol::formats;
use crate::protocol::values::{field, int_field, is_true, str_field};
use serde_json::Value;

/// Partita in un elenco: voce di `GET /api/matches/live` o di `GET /api/matches/active`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct MatchListing {
    pub match_id: String,
    pub players: Vec<String>,
    pub format_label: String,
    pub game_number: i64,
    pub score: String,
    pub stakes: String,
    pub watchable: bool,
    pub spectator_count: i64,
    pub raw: Value,
}

impl MatchListing {
    pub fn from_value(d: &Value) -> MatchListing {
        let id = match d.get("matchId") {
            Some(v) => crate::protocol::values::to_str(v),
            None => str_field(d, "id"),
        };
        let mut players: Vec<String> = Vec::new();
        if let Value::Array(parts) = field(d, "participants") {
            for p in parts.iter().filter(|p| p.is_object()) {
                let n = str_field(p, "username");
                if !n.is_empty() {
                    players.push(n);
                }
            }
        } else {
            for k in ["player1", "player2"] {
                let p = field(d, k);
                if p.is_object() {
                    let n = str_field(p, "username");
                    if !n.is_empty() {
                        players.push(n);
                    }
                }
            }
        }
        if players.is_empty() {
            let opp = str_field(d, "opponentUsername");
            if !opp.is_empty() {
                players.push(opp);
            }
        }
        // `participants` può ripetere un giocatore: un nome una volta.
        let mut seen: Vec<String> = Vec::new();
        for p in players {
            if !seen.contains(&p) {
                seen.push(p);
            }
        }
        MatchListing {
            raw: d.clone(),
            match_id: id,
            players: seen,
            format_label: formats::label(&str_field(d, "format"), &str_field(d, "formatId")),
            game_number: int_field(d, "gameNumber"),
            score: str_field(d, "score"),
            stakes: str_field(d, "stakes"),
            watchable: is_true(d, "watchable"),
            spectator_count: int_field(d, "spectatorCount"),
        }
    }
}
