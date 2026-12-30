use super::card::array_field;
use super::gstr;
use crate::convert::dictionary_to_json;
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Ciò che il server chiede al giocatore (sostituisce `pending_action.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct PendingAction {
    /// Proprietà `type` in GDScript (`type` è una parola riservata in Rust).
    #[var(rename = type)]
    pub kind: GString,
    #[var]
    pub message: GString,
    #[var]
    pub min_count: i64,
    #[var]
    pub max_count: i64,
    #[var]
    pub string_options: VarArray,
    #[var]
    pub prompt_version: i64,
    #[var]
    pub raw: VarDictionary,
}

impl PendingAction {
    pub fn build(d: VarDictionary) -> Gd<PendingAction> {
        let p = core::PendingAction::from_value(&dictionary_to_json(&d));
        let string_options = array_field(&d, "stringOptions");
        Gd::from_init_fn(|_| PendingAction {
            kind: gstr(&p.r#type),
            message: gstr(&p.message),
            min_count: p.min_count,
            max_count: p.max_count,
            string_options,
            prompt_version: p.prompt_version,
            raw: d,
        })
    }
}

#[godot_api]
impl PendingAction {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<PendingAction> {
        PendingAction::build(d)
    }
}
