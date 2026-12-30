use super::card::array_field;
use super::{int_of, str_of};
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
        let string_options = array_field(&d, "stringOptions");
        Gd::from_init_fn(|_| PendingAction {
            kind: str_of(&d, "type"),
            message: str_of(&d, "message"),
            min_count: int_of(&d, "min"),
            max_count: int_of(&d, "max"),
            string_options,
            prompt_version: int_of(&d, "promptVersion"),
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
