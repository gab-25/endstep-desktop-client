//! Regole di `match_service.gd` senza socket né segnali: cosa fare di un delta, eventi già visti
//! dopo un riaggancio, confronto delle richieste, fine del match, payload di SET_AUTO_YIELDS.

use crate::protocol::values::to_int;
use serde_json::{Value, json};
use std::collections::HashSet;

#[derive(Debug, Clone, PartialEq)]
pub enum DeltaDecision {
    /// Vecchio o duplicato: ignorato senza PING, come il sito.
    Ignore,
    /// Va chiesto lo stato completo, con questa causa.
    Resync(&'static str),
    /// Il delta parte dallo stato che abbiamo: si applica.
    Apply,
}

/// GAME_DELTA dal socket principale: `seq` dell'involucro (-1 se assente), `last_seq` dell'ultimo
/// stato applicato, `has_state` se c'è uno stato.
pub fn delta_decision(seq: i64, last_seq: i64, has_state: bool, payload: &Value) -> DeltaDecision {
    if seq >= 0 && seq <= last_seq {
        return DeltaDecision::Ignore;
    }
    if !has_state {
        return DeltaDecision::Resync("delta_gap");
    }
    if to_int(payload.get("baseSeq").unwrap_or(&Value::Null), -2) != last_seq {
        return DeltaDecision::Resync("base");
    }
    DeltaDecision::Apply
}

/// Eventi già visti (per `sequenceNumber`) dopo un riaggancio; GAME_STARTED ricomincia.
#[derive(Debug, Default)]
pub struct SeenEvents {
    seen: HashSet<i64>,
}

impl SeenEvents {
    /// true se l'evento va consegnato.
    pub fn accept(&mut self, e: &Value) -> bool {
        let started = e.get("type").and_then(Value::as_str) == Some("GAME_STARTED");
        match e.get("sequenceNumber") {
            Some(n) => {
                let k = to_int(n, 0);
                if self.seen.contains(&k) {
                    return false;
                }
                if started {
                    self.seen.clear();
                }
                self.seen.insert(k);
            }
            None if started => self.seen.clear(),
            None => {}
        }
        true
    }

    pub fn clear(&mut self) {
        self.seen.clear();
    }
}

/// Richieste diverse per tipo, versione o testo; `(tipo, promptVersion, messaggio)`.
pub fn prompt_differs(a: Option<(&str, i64, &str)>, b: Option<(&str, i64, &str)>) -> bool {
    match (a, b) {
        (Some(a), Some(b)) => a != b,
        (None, None) => false,
        _ => true,
    }
}

pub fn is_match_over(p: &Value) -> bool {
    p.get("matchScore").and_then(|s| s.get("isMatchOver")) == Some(&Value::Bool(true))
}

pub fn auto_yields_payload(disabled: bool, always_order_graveyard: bool) -> Value {
    let mut d = json!({"type": "SET_AUTO_YIELDS", "autoYieldAbilityKeys": [], "triggerAccept": [],
        "triggerDecline": [], "autoYieldsDisabled": disabled});
    if always_order_graveyard {
        d["alwaysOrderGraveyard"] = json!(true);
    }
    d
}
