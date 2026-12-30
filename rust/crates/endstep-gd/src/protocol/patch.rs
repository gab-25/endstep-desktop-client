//! `Patch` e `GameDelta` (sostituiscono `patch.gd` e `game_delta.gd`).

use crate::convert::{dictionary_to_json, json_to_variant, variant_to_json};
use endstep_core::protocol::{game_delta, patch};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Patch {
    base: Base<RefCounted>,
}

#[godot_api]
impl Patch {
    #[func]
    fn apply(prev: Variant, p: VarDictionary) -> Variant {
        json_to_variant(&patch::apply(&variant_to_json(&prev), &dictionary_to_json(&p)))
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct GameDelta {
    base: Base<RefCounted>,
}

#[godot_api]
impl GameDelta {
    /// Nuovo dizionario di stato, o `null` se il delta non si può applicare. `base_raw` non si
    /// modifica.
    #[func]
    fn apply(base_raw: VarDictionary, payload: VarDictionary) -> Variant {
        match game_delta::apply(&dictionary_to_json(&base_raw), &dictionary_to_json(&payload)) {
            Some(v) => json_to_variant(&v),
            None => Variant::nil(),
        }
    }
}
