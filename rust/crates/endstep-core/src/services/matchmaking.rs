//! Regole pure dell'autoload `Matchmaking` (`matchmaking.gd`): corpo di `POST /api/queue`, il
//! tavolo proprio da annunciare dal ripiego dell'elenco, durate. Stato della coda, socket e
//! segnali restano GDScript.

use crate::protocol::values::to_str;
use serde_json::{Map, Value, json};

pub const GAP_MIN: i64 = 25;
pub const GAP_MAX: i64 = 1000;

/// Corpo di `POST /api/queue` come `tS` del sito. `rating_range` 0 = "Any"; senza `ladder` ogni
/// `stakes` diventa "either".
pub fn queue_body(selection: &[Value], stakes: &str, length: &str, rating_range: i64, ladder: bool) -> Value {
    let mut formats: Vec<String> = Vec::new();
    let mut intents = Vec::new();
    let mut ranges = Map::new();
    let mut decks = Map::new();
    let gap = if rating_range <= 0 { 0 } else { rating_range.clamp(GAP_MIN, GAP_MAX) };
    for e in selection.iter().filter(|e| e.is_object()) {
        let f = e.get("format_id").map(to_str).unwrap_or_default();
        if f.is_empty() || formats.contains(&f) {
            continue;
        }
        formats.push(f.clone());
        let ranked = e.get("ranked") == Some(&Value::Bool(true));
        let mut s = e.get("stakes").map(to_str).unwrap_or_else(|| stakes.to_string());
        let l = e.get("length").map(to_str).unwrap_or_else(|| length.to_string());
        if !ladder {
            s = "either".into();
        } else if !ranked {
            s = "casual".into();
        }
        if gap > 0 && ranked && s != "casual" {
            ranges.insert(f.clone(), json!(gap));
        }
        intents.push(json!({"format": f, "stakes": s, "length": l}));
        let d = e.get("deck_id").map(to_str).unwrap_or_default();
        if !d.is_empty() {
            decks.insert(f, json!(d));
        }
    }
    json!({"formats": formats, "stakes": if ladder { stakes } else { "either" }, "length": length,
        "intents": intents, "ratingRange": ranges, "decks": decks})
}

/// Ripiego del sito (`ox`): il tavolo `waiting` con `readyDeadlineAt` futuro e un posto di `me`,
/// non ancora annunciato (`opened`), con la scadenza più lontana.
pub fn best_mine<'a>(tables: &'a [Value], me: &str, now_ms: f64, opened: &[String]) -> Option<&'a Value> {
    if me.is_empty() {
        return None;
    }
    tables
        .iter()
        .filter(|d| d.get("status").and_then(Value::as_str) == Some("waiting"))
        .filter(|d| d.get("readyDeadlineAt").and_then(Value::as_f64).is_some_and(|t| t > now_ms))
        .filter(|d| {
            let id = d.get("id").map(to_str).unwrap_or_default();
            !id.is_empty() && !opened.contains(&id)
        })
        .filter(|d| {
            d.get("seats").and_then(Value::as_array).is_some_and(|seats| {
                seats.iter().any(|s| s.get("user_id").map(to_str).unwrap_or_default() == me)
            })
        })
        .fold(None, |best: Option<&Value>, d| {
            let t = d["readyDeadlineAt"].as_f64().unwrap_or(0.0);
            match best {
                Some(b) if b["readyDeadlineAt"].as_f64().unwrap_or(0.0) >= t => Some(b),
                _ => Some(d),
            }
        })
}

#[derive(Debug, Clone, PartialEq)]
pub enum Duration {
    /// "%ds"
    Seconds(i64),
    /// "%dm %02ds"
    Minutes(i64, i64),
    /// "%dh %02dm"
    Hours(i64, i64),
}

pub fn duration(secs: i64) -> Duration {
    if secs < 60 {
        Duration::Seconds(secs)
    } else if secs < 3600 {
        Duration::Minutes(secs / 60, secs % 60)
    } else {
        Duration::Hours(secs / 3600, (secs % 3600) / 60)
    }
}
