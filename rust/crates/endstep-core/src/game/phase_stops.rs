//! Quando inviare SET_PHASE_STOPS dal vivo, come `phase_stops_policy.gd`: al primo stato e a ogni
//! GAME_STARTED di una gara nuova (dopo un GAME_OUTCOME, con `matchScore.gameNumber` cambiato o
//! con `matchScore.gamesPlayed` cresciuto). Lo stato arriva come `(gameId, matchScore)`.

use crate::protocol::values::to_int;
use serde_json::Value;

type St<'a> = Option<(&'a str, &'a Value)>;

pub fn game_number(score: Option<&Value>) -> i64 {
    match score.filter(|s| s.is_object()) {
        Some(s) => to_int(s.get("gameNumber").unwrap_or(&Value::Null), 1),
        None => 1,
    }
}

/// `matchScore.gamesPlayed`, -1 se assente.
pub fn games_played(score: Option<&Value>) -> i64 {
    match score.filter(|s| s.is_object()) {
        Some(s) => to_int(s.get("gamesPlayed").unwrap_or(&Value::Null), -1),
        None => -1,
    }
}

#[derive(Debug, Clone)]
pub struct PhaseStops {
    sent_for: String,
    sent: bool,
    game_number: i64,
    games_played: i64,
    outcome_since: bool,
}

impl Default for PhaseStops {
    fn default() -> Self {
        PhaseStops { sent_for: String::new(), sent: false, game_number: -1, games_played: -1, outcome_since: false }
    }
}

impl PhaseStops {
    pub fn reset(&mut self) {
        *self = PhaseStops::default();
    }

    /// true se per questo stato vanno inviati gli stop (e registra l'invio).
    pub fn on_state(&mut self, st: St) -> bool {
        let Some((gid, score)) = st.filter(|(g, _)| !g.is_empty()) else { return false };
        if gid == self.sent_for {
            return false;
        }
        let before = std::mem::replace(&mut self.sent_for, gid.to_string());
        if before == "*" {
            if self.games_played < 0 {
                self.games_played = games_played(Some(score));
            }
            return false;
        }
        self.mark(Some(score));
        true
    }

    /// true se per questo evento vanno inviati gli stop (e registra l'invio).
    pub fn on_event(&mut self, kind: &str, st: St) -> bool {
        match kind {
            "GAME_OUTCOME" => {
                self.outcome_since = true;
                false
            }
            "GAME_STARTED" => {
                let score = st.map(|(_, s)| s);
                if self.sent
                    && !self.outcome_since
                    && game_number(score) == self.game_number
                    && !(self.games_played >= 0 && games_played(score) > self.games_played)
                {
                    return false;
                }
                self.sent_for = match st {
                    Some((g, _)) if !g.is_empty() => g.to_string(),
                    _ => "*".into(),
                };
                self.mark(score);
                true
            }
            _ => false,
        }
    }

    fn mark(&mut self, score: Option<&Value>) {
        self.sent = true;
        self.game_number = game_number(score);
        self.games_played = games_played(score);
        self.outcome_since = false;
    }
}
