//! `JsonUtil`: parsing JSON senza errori del motore (sostituisce `json_util.gd`).

use crate::convert::json_to_variant;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct JsonUtil {
    base: Base<RefCounted>,
}

#[godot_api]
impl JsonUtil {
    /// I float interi (entro ±2^53) tornano `int`; `null` se il testo non è JSON valido.
    #[func]
    fn parse(text: GString) -> Variant {
        match endstep_core::json::parse(&text.to_string()) {
            Some(v) => json_to_variant(&v),
            None => Variant::nil(),
        }
    }
}
