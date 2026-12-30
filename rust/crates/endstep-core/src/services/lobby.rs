//! Regole pure dell'autoload `Lobby` (`lobby.gd`): percorsi e tempi degli elenchi del sito e
//! forma accettata di ogni risposta. Interesse, timer, socket e segnali restano GDScript.

use serde_json::Value;

pub const LISTS: [&str; 6] = ["lobbies", "lobbiesMine", "spectatable", "activeMatches", "activeDrafts", "queue"];
pub const LIST_PATHS: [(&str, &str); 6] = [
    ("lobbies", "/api/lobbies"),
    ("lobbiesMine", "/api/lobbies/mine"),
    ("spectatable", "/api/matches/live"),
    ("activeMatches", "/api/matches/active"),
    ("activeDrafts", "/api/drafts/active"),
    ("queue", "/api/queue"),
];
pub const STALE_SECS: [(&str, f64); 6] = [
    ("lobbies", 3.0),
    ("lobbiesMine", 3.0),
    ("spectatable", 3.0),
    ("activeMatches", 5.0),
    ("activeDrafts", 5.0),
    ("queue", 30.0),
];

/// Il contenuto utile della risposta dell'elenco `list` (l'array delle voci, o per `queue` il
/// dizionario intero); `None` se la risposta non ha la forma attesa.
pub fn list_source(list: &str, data: &Value) -> Option<Value> {
    let inner = |key: &str| match data.get(key) {
        Some(Value::Array(a)) => Some(Value::Array(a.clone())),
        _ => data.is_array().then(|| data.clone()),
    };
    match list {
        "lobbies" | "lobbiesMine" => inner("lobbies"),
        "spectatable" => data.get("games").filter(|g| g.is_array()).cloned(),
        "activeMatches" => data.is_array().then(|| data.clone()),
        "activeDrafts" => inner("drafts"),
        "queue" => data.get("rows").filter(|r| r.is_array()).map(|_| data.clone()),
        _ => None,
    }
}
