//! `GameActionsCore`: payload delle azioni di gioco (la facciata `game_actions.gd` resta per i
//! default `null` di `declare_attackers` e `declare_blockers`).

use crate::convert::{array_values, json_to_dictionary, variant_to_json};
use endstep_core::game::actions as core;
use godot::prelude::*;
use serde_json::Value;

fn list(v: &Variant) -> Value {
    Value::Array(array_values(v))
}

fn optional(v: &Variant) -> Option<Value> {
    (!v.is_nil()).then(|| variant_to_json(v))
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct GameActionsCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl GameActionsCore {
    /// `{type}` senza altri campi.
    #[func]
    fn simple(kind: GString) -> VarDictionary {
        json_to_dictionary(&core::simple(&kind.to_string(), &[]))
    }

    #[func]
    fn play_card(card_id: i64, ability_index: i64, auto_pass: bool) -> VarDictionary {
        json_to_dictionary(&core::play_card(card_id, ability_index, auto_pass))
    }

    #[func]
    fn card_action(kind: GString, card_id: i64) -> VarDictionary {
        json_to_dictionary(&core::simple(&kind.to_string(), &[("cardId", card_id.into())]))
    }

    #[func]
    fn yes(value: GString) -> VarDictionary {
        json_to_dictionary(&core::yes(&value.to_string()))
    }

    #[func]
    fn keep_hand(keep: bool) -> VarDictionary {
        let kind = if keep { "KEEP_HAND" } else { "MULLIGAN" };
        json_to_dictionary(&core::simple(kind, &[("keepHand", keep.into())]))
    }

    #[func]
    fn declare_attackers(ids: Variant, defenders: Variant) -> VarDictionary {
        let d = optional(&defenders);
        json_to_dictionary(&core::declare_attackers(&list(&ids), d.as_ref()))
    }

    #[func]
    fn declare_blockers(blocks: VarDictionary, assignments: Variant) -> VarDictionary {
        let a = optional(&assignments);
        json_to_dictionary(&core::declare_blockers(&variant_to_json(&blocks.to_variant()), a.as_ref()))
    }

    #[func]
    fn ordered(kind: GString, ids: Variant) -> VarDictionary {
        json_to_dictionary(&core::ordered(&kind.to_string(), &list(&ids)))
    }

    #[func]
    fn number(kind: GString, n: i64) -> VarDictionary {
        json_to_dictionary(&core::number(&kind.to_string(), n))
    }

    #[func]
    fn string_choice(kind: GString, value: GString) -> VarDictionary {
        json_to_dictionary(&core::string_choice(&kind.to_string(), &value.to_string()))
    }

    /// `CHOOSE_MODE` con `orderedCards` vuoto; `cancel` aggiunge `cancel: true`.
    #[func]
    fn empty_modes(cancel: bool) -> VarDictionary {
        let mut fields = vec![("orderedCards", Value::Array(vec![]))];
        if cancel {
            fields.push(("cancel", Value::Bool(true)));
        }
        json_to_dictionary(&core::simple("CHOOSE_MODE", &fields))
    }
}
