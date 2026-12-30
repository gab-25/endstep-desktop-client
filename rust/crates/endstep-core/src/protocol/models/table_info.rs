use super::seat_info::SeatInfo;
use crate::protocol::values::{field, is_true, object_field, str_field, to_str};
use serde_json::Value;

/// Tavolo (lobby) di `POST /lobbies`, `GET /lobbies/{id}`, `join` e `LOBBY_UPDATE`.
/// Il codice d'invito è un segreto: mai nei log.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TableInfo {
    pub id: String,
    pub name: String,
    pub status: String,
    pub is_private: bool,
    pub invite_code: String,
    pub host_user_id: String,
    pub config: Value,
    pub visibility: String,
    pub ready: Vec<String>,
    pub match_id: String,
    pub deck_format: Value,
    pub seats: Vec<SeatInfo>,
    pub cell: String,
    pub raw: Value,
}

impl TableInfo {
    pub fn from_value(d: &Value) -> TableInfo {
        let mut t = TableInfo {
            raw: d.clone(),
            id: str_field(d, "id"),
            name: str_field(d, "name"),
            status: str_field(d, "status"),
            is_private: is_true(d, "is_private"),
            invite_code: str_field(d, "invite_code"),
            host_user_id: str_field(d, "host_user_id"),
            config: object_field(d, "config"),
            visibility: str_field(d, "visibility"),
            match_id: str_field(d, "matchId"),
            deck_format: object_field(d, "deckFormat"),
            ..Default::default()
        };
        if t.visibility.is_empty() {
            if let Value::Bool(p) = field(d, "is_private") {
                t.visibility = if *p { "private" } else { "public" }.into();
            }
        }
        if let Value::Array(list) = field(d, "ready") {
            for u in list {
                if let Value::String(s) = u
                    && !s.is_empty()
                {
                    t.ready.push(s.clone());
                }
            }
        }
        let socket = field(d, "cellSocket");
        if socket.is_object() {
            t.cell = str_field(socket, "cell");
        }
        let decks = object_field(&t.config, "seatDecks");
        if let Value::Array(list) = field(d, "seats") {
            for e in list.iter().filter(|e| e.is_object()) {
                let mut s = SeatInfo::from_value(e);
                s.is_host = !s.user_id.is_empty() && s.user_id == t.host_user_id;
                s.deck_id = to_str(field(&decks, &s.user_id));
                t.seats.push(s);
            }
        }
        if let Value::Array(bots) = field(&t.config, "botSeats").clone() {
            let mut next = t.seats.iter().map(|s| s.index + 1).max().unwrap_or(0).max(0);
            for b in bots.iter().filter(|b| b.is_object()) {
                t.seats.push(SeatInfo {
                    raw: b.clone(),
                    index: next,
                    is_bot: true,
                    user_id: str_field(b, "id"),
                    deck_id: str_field(b, "deckId"),
                    ..Default::default()
                });
                next += 1;
            }
        }
        t
    }

    pub fn is_host(&self, user_id: &str) -> bool {
        !user_id.is_empty() && user_id == self.host_user_id
    }

    /// true se `user_id` ha un posto (non un bot).
    pub fn has_seat(&self, user_id: &str) -> bool {
        !user_id.is_empty() && self.seats.iter().any(|s| !s.is_bot && s.user_id == user_id)
    }

    pub fn is_ready(&self, user_id: &str) -> bool {
        !user_id.is_empty() && self.ready.iter().any(|u| u == user_id)
    }
}
