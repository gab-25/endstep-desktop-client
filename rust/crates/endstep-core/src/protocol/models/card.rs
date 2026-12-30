use crate::protocol::values::{field, int_field, is_true, str_field};
use serde_json::{Value, json};

pub const HIDDEN: &str = "Hidden card";

/// Carta di una zona. Gli id numerici possono arrivare come stringa: si convertono a int.
#[derive(Debug, Clone, PartialEq)]
pub struct Card {
    pub id: i64,
    pub name: String,
    pub zone: String,
    pub owner_id: String,
    pub controller_id: String,
    pub tapped: bool,
    pub face_down: bool,
    pub is_token: bool,
    pub power: i64,
    pub toughness: i64,
    pub damage: i64,
    pub types: Value,
    pub subtypes: Value,
    pub counters: Value,
    pub mana_cost: String,
    pub oracle_text: String,
    pub set_code: String,
    pub collector_number: String,
    pub summoning_sick: bool,
    pub raw: Value,
}

fn array_or_empty(v: &Value) -> Value {
    if v.is_array() { v.clone() } else { json!([]) }
}

impl Card {
    pub fn from_value(d: &Value) -> Card {
        let counters = field(d, "counters");
        Card {
            raw: d.clone(),
            id: int_field(d, "id"),
            name: str_field(d, "name"),
            zone: str_field(d, "zone"),
            owner_id: str_field(d, "ownerId"),
            controller_id: str_field(d, "controllerId"),
            tapped: is_true(d, "tapped"),
            face_down: is_true(d, "faceDown"),
            is_token: is_true(d, "isToken"),
            power: int_field(d, "power"),
            toughness: int_field(d, "toughness"),
            damage: int_field(d, "damage"),
            types: array_or_empty(field(d, "types")),
            subtypes: array_or_empty(field(d, "subtypes")),
            counters: if counters.is_object() || counters.is_array() { counters.clone() } else { json!({}) },
            mana_cost: str_field(d, "manaCost"),
            oracle_text: str_field(d, "oracleText"),
            summoning_sick: is_true(d, "hasSummoningSickness"),
            set_code: str_field(d, "selectedSetCode"),
            collector_number: str_field(d, "selectedCollectorNumber"),
        }
    }

    /// Carte da un array; voci non oggetto scartate.
    pub fn list_from(v: &Value) -> Vec<Card> {
        match v {
            Value::Array(items) => items.iter().filter(|e| e.is_object()).map(Card::from_value).collect(),
            _ => Vec::new(),
        }
    }

    pub fn is_hidden(&self) -> bool {
        self.name == HIDDEN || (self.face_down && self.name.is_empty())
    }
}
