//! `PhaseStopsPolicy` (sostituisce `phase_stops_policy.gd`): quando inviare SET_PHASE_STOPS.

use crate::convert::variant_to_json;
use crate::protocol::models::game_state::GameState;
use endstep_core::game::phase_stops::{self as core, PhaseStops};
use godot::prelude::*;
use serde_json::Value;

fn state_of(st: &Option<Gd<GameState>>) -> Option<(String, Value)> {
    st.as_ref().map(|g| {
        let g = g.bind();
        let score = g.raw.get("matchScore").map(|v| variant_to_json(&v)).unwrap_or(Value::Null);
        (g.game_id.to_string(), score)
    })
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct PhaseStopsPolicy {
    base: Base<RefCounted>,
    inner: PhaseStops,
}

#[godot_api]
impl PhaseStopsPolicy {
    #[func]
    fn reset(&mut self) {
        self.inner.reset();
    }

    /// true se per questo stato vanno inviati gli stop (e registra l'invio).
    #[func]
    fn on_state(&mut self, st: Option<Gd<GameState>>) -> bool {
        let s = state_of(&st);
        self.inner.on_state(s.as_ref().map(|(g, v)| (g.as_str(), v)))
    }

    /// true se per questo evento vanno inviati gli stop (e registra l'invio).
    #[func]
    fn on_event(&mut self, e: VarDictionary, st: Option<Gd<GameState>>) -> bool {
        let s = state_of(&st);
        let kind = e.get("type").map(|t| t.to_string()).unwrap_or_default();
        self.inner.on_event(&kind, s.as_ref().map(|(g, v)| (g.as_str(), v)))
    }

    #[func]
    fn game_number(st: Option<Gd<GameState>>) -> i64 {
        core::game_number(state_of(&st).as_ref().map(|(_, v)| v))
    }

    /// `matchScore.gamesPlayed`, -1 se assente.
    #[func]
    fn games_played(st: Option<Gd<GameState>>) -> i64 {
        core::games_played(state_of(&st).as_ref().map(|(_, v)| v))
    }
}
