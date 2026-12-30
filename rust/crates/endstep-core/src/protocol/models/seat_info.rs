use crate::protocol::values::{int_field, str_field};
use serde_json::Value;

/// Posto di un tavolo: voce di `seats` `{seat_number, user_id, username, identityHidden?}`.
/// `is_host` e `deck_id` li completa `TableInfo`; `deck_name` lo riempie chi conosce i deck.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct SeatInfo {
    pub index: i64,
    pub user_id: String,
    pub username: String,
    pub is_bot: bool,
    pub deck_id: String,
    pub deck_name: String,
    pub is_host: bool,
    pub raw: Value,
}

impl SeatInfo {
    pub fn from_value(d: &Value) -> SeatInfo {
        SeatInfo {
            raw: d.clone(),
            index: int_field(d, "seat_number"),
            user_id: str_field(d, "user_id"),
            username: str_field(d, "username"),
            ..Default::default()
        }
    }
}
