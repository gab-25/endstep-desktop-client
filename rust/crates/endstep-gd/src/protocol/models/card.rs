use super::{int_of, str_of, true_of};
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Carta di una zona (sostituisce `card.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Card {
    #[var]
    pub id: i64,
    #[var]
    pub name: GString,
    #[var]
    pub zone: GString,
    #[var]
    pub owner_id: GString,
    #[var]
    pub controller_id: GString,
    #[var]
    pub tapped: bool,
    #[var]
    pub face_down: bool,
    #[var]
    pub is_token: bool,
    #[var]
    pub power: i64,
    #[var]
    pub toughness: i64,
    #[var]
    pub damage: i64,
    #[var]
    pub types: VarArray,
    #[var]
    pub subtypes: VarArray,
    #[var]
    #[init(val = VarDictionary::new().to_variant())]
    pub counters: Variant,
    #[var]
    pub mana_cost: GString,
    #[var]
    pub oracle_text: GString,
    #[var]
    pub set_code: GString,
    #[var]
    pub collector_number: GString,
    #[var]
    pub summoning_sick: bool,
    #[var]
    pub raw: VarDictionary,
}

/// `d[key]` se è un array (lo stesso oggetto), altrimenti un array nuovo.
pub fn array_field(d: &VarDictionary, key: &str) -> VarArray {
    d.get(key).and_then(|v| v.try_to::<VarArray>().ok()).unwrap_or_default()
}

/// `Card.to_int`: intero da int, float (troncato) o stringa intera; altrimenti `default`.
pub fn variant_to_int(v: &Variant, default: i64) -> i64 {
    match v.get_type() {
        VariantType::INT => v.to::<i64>(),
        VariantType::FLOAT => v.to::<f64>() as i64,
        VariantType::STRING | VariantType::STRING_NAME => {
            let s = v.to_string();
            if s.is_empty() {
                return default;
            }
            endstep_core::protocol::values::to_int(&serde_json::Value::String(s), default)
        }
        _ => default,
    }
}

/// `Card.to_str`: "" per null, altrimenti `str(v)`.
pub fn variant_to_str(v: &Variant) -> GString {
    if v.is_nil() { GString::new() } else { v.stringify() }
}

impl Card {
    pub fn build(d: VarDictionary) -> Gd<Card> {
        let counters = match d.get("counters") {
            Some(v) if matches!(v.get_type(), VariantType::DICTIONARY | VariantType::ARRAY) => v,
            _ => VarDictionary::new().to_variant(),
        };
        Gd::from_init_fn(|_| Card {
            id: int_of(&d, "id"),
            name: str_of(&d, "name"),
            zone: str_of(&d, "zone"),
            owner_id: str_of(&d, "ownerId"),
            controller_id: str_of(&d, "controllerId"),
            tapped: true_of(&d, "tapped"),
            face_down: true_of(&d, "faceDown"),
            is_token: true_of(&d, "isToken"),
            power: int_of(&d, "power"),
            toughness: int_of(&d, "toughness"),
            damage: int_of(&d, "damage"),
            types: array_field(&d, "types"),
            subtypes: array_field(&d, "subtypes"),
            counters,
            mana_cost: str_of(&d, "manaCost"),
            oracle_text: str_of(&d, "oracleText"),
            set_code: str_of(&d, "selectedSetCode"),
            collector_number: str_of(&d, "selectedCollectorNumber"),
            summoning_sick: true_of(&d, "hasSummoningSickness"),
            raw: d,
        })
    }

    pub fn build_list(v: Option<Variant>) -> Array<Gd<Card>> {
        let mut out = Array::new();
        if let Some(arr) = v.and_then(|v| v.try_to::<VarArray>().ok()) {
            for e in arr.iter_shared() {
                if let Ok(d) = e.try_to::<VarDictionary>() {
                    out.push(&Card::build(d));
                }
            }
        }
        out
    }
}

#[godot_api]
impl Card {
    #[func]
    fn to_int(v: Variant, #[opt(default = 0)] default: i64) -> i64 {
        variant_to_int(&v, default)
    }

    #[func]
    fn to_str(v: Variant) -> GString {
        variant_to_str(&v)
    }

    #[func]
    fn from_dict(d: VarDictionary) -> Gd<Card> {
        Card::build(d)
    }

    #[func]
    fn list_from(v: Variant) -> Array<Gd<Card>> {
        Card::build_list(Some(v))
    }

    #[func]
    fn is_hidden(&self) -> bool {
        self.name == core::HIDDEN || (self.face_down && self.name.is_empty())
    }
}
