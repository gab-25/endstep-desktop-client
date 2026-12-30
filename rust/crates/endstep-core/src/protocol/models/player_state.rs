use super::card::Card;
use crate::protocol::values::{field, int_field, str_field};
use serde_json::Value;

#[derive(Debug, Clone, PartialEq)]
pub struct PlayerState {
    pub id: String,
    pub name: String,
    pub life: i64,
    pub library_size: i64,
    pub hand_size: i64,
    pub hand: Vec<Card>,
    pub battlefield: Vec<Card>,
    pub graveyard: Vec<Card>,
    pub exile: Vec<Card>,
    pub raw: Value,
}

impl PlayerState {
    pub fn from_value(d: &Value) -> PlayerState {
        PlayerState {
            raw: d.clone(),
            id: str_field(d, "id"),
            name: str_field(d, "name"),
            life: int_field(d, "life"),
            library_size: int_field(d, "librarySize"),
            hand_size: int_field(d, "handSize"),
            hand: Card::list_from(field(d, "hand")),
            battlefield: Card::list_from(field(d, "battlefield")),
            graveyard: Card::list_from(field(d, "graveyard")),
            exile: Card::list_from(field(d, "exile")),
        }
    }
}
