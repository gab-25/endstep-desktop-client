use super::gstr;
use crate::convert::dictionary_to_json;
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
        let c = core::Card::from_value(&dictionary_to_json(&d));
        let counters = match d.get("counters") {
            Some(v) if matches!(v.get_type(), VariantType::DICTIONARY | VariantType::ARRAY) => v,
            _ => VarDictionary::new().to_variant(),
        };
        let types = array_field(&d, "types");
        let subtypes = array_field(&d, "subtypes");
        Gd::from_init_fn(|_| Card {
            id: c.id,
            name: gstr(&c.name),
            zone: gstr(&c.zone),
            owner_id: gstr(&c.owner_id),
            controller_id: gstr(&c.controller_id),
            tapped: c.tapped,
            face_down: c.face_down,
            is_token: c.is_token,
            power: c.power,
            toughness: c.toughness,
            damage: c.damage,
            types,
            subtypes,
            counters,
            mana_cost: gstr(&c.mana_cost),
            oracle_text: gstr(&c.oracle_text),
            set_code: gstr(&c.set_code),
            collector_number: gstr(&c.collector_number),
            summoning_sick: c.summoning_sick,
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
        self.name.to_string() == core::HIDDEN || (self.face_down && self.name.is_empty())
    }
}
