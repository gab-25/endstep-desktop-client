//! `MatchRules`, `SeenEvents` e `BotMatchCore`: regole di `MatchService` e `BotMatch` (che restano
//! GDScript per socket, segnali e richieste).

use crate::convert::{json_to_dictionary, json_to_variant, variant_to_json};
use crate::protocol::models::pending_action::PendingAction;
use endstep_core::game::{bot_match, match_rules as core};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct MatchRules {
    base: Base<RefCounted>,
}

#[godot_api]
impl MatchRules {
    /// "ignore", "apply" oppure "resync:<causa>" per un GAME_DELTA del socket principale.
    #[func]
    fn delta_decision(seq: i64, last_seq: i64, has_state: bool, payload: VarDictionary) -> GString {
        let d = core::delta_decision(seq, last_seq, has_state, &variant_to_json(&payload.to_variant()));
        let s = match d {
            core::DeltaDecision::Ignore => "ignore".to_string(),
            core::DeltaDecision::Apply => "apply".to_string(),
            core::DeltaDecision::Resync(cause) => format!("resync:{cause}"),
        };
        GString::from(s.as_str())
    }

    #[func]
    fn prompt_differs(a: Option<Gd<PendingAction>>, b: Option<Gd<PendingAction>>) -> bool {
        let key = |p: &Option<Gd<PendingAction>>| {
            p.as_ref().map(|p| {
                let p = p.bind();
                (p.kind.to_string(), p.prompt_version, p.message.to_string())
            })
        };
        let (ka, kb) = (key(&a), key(&b));
        core::prompt_differs(
            ka.as_ref().map(|(t, v, m)| (t.as_str(), *v, m.as_str())),
            kb.as_ref().map(|(t, v, m)| (t.as_str(), *v, m.as_str())),
        )
    }

    #[func]
    fn is_match_over(p: VarDictionary) -> bool {
        core::is_match_over(&variant_to_json(&p.to_variant()))
    }

    #[func]
    fn auto_yields_payload(disabled: bool, always_order_graveyard: bool) -> VarDictionary {
        json_to_dictionary(&core::auto_yields_payload(disabled, always_order_graveyard))
    }
}

/// Eventi già visti dopo un riaggancio (per `sequenceNumber`; GAME_STARTED ricomincia).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct SeenEvents {
    base: Base<RefCounted>,
    inner: core::SeenEvents,
}

#[godot_api]
impl SeenEvents {
    /// true se l'evento va consegnato.
    #[func]
    fn accept(&mut self, e: VarDictionary) -> bool {
        self.inner.accept(&variant_to_json(&e.to_variant()))
    }

    #[func]
    fn clear(&mut self) {
        self.inner.clear();
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct BotMatchCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl BotMatchCore {
    #[func]
    fn lobby_config(deck: VarDictionary) -> VarDictionary {
        json_to_dictionary(&bot_match::lobby_config(&variant_to_json(&deck.to_variant())))
    }

    #[func]
    fn parse_decks(data: Variant) -> VarArray {
        json_to_variant(&bot_match::parse_decks(&variant_to_json(&data))).to()
    }

    #[func]
    fn is_guest(user: VarDictionary) -> bool {
        bot_match::is_guest(&variant_to_json(&user.to_variant()))
    }
}
