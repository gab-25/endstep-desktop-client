//! `LobbyCore` e `MatchmakingCore`: regole pure degli autoload `Lobby` e `Matchmaking` (che
//! restano GDScript per interesse, timer, socket, stato della coda e segnali).

use crate::convert::{array_items, array_values, json_to_dictionary, json_to_variant, variant_to_json};
use endstep_core::services::{lobby, matchmaking};
use godot::classes::TranslationServer;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct LobbyCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl LobbyCore {
    /// Il contenuto utile della risposta dell'elenco `list`, `null` se la forma non è quella attesa.
    #[func]
    fn list_source(list: GString, data: Variant) -> Variant {
        lobby::list_source(&list.to_string(), &variant_to_json(&data)).map(|v| json_to_variant(&v)).unwrap_or_default()
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct MatchmakingCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl MatchmakingCore {
    #[func]
    fn queue_body(selection: Variant, stakes: GString, length: GString, rating_range: i64, ladder: bool) -> VarDictionary {
        json_to_dictionary(&matchmaking::queue_body(
            &array_values(&selection),
            &stakes.to_string(),
            &length.to_string(),
            rating_range,
            ladder,
        ))
    }

    /// Il tavolo proprio da annunciare, `{}` se nessuno.
    #[func]
    fn best_mine(tables: Variant, me: GString, now_ms: f64, opened: Variant) -> VarDictionary {
        let list = array_values(&tables);
        let opened: Vec<String> = array_items(&opened).iter().map(|v| v.to_string()).collect();
        matchmaking::best_mine(&list, &me.to_string(), now_ms, &opened).map(json_to_dictionary).unwrap_or_default()
    }

    /// Durata leggibile ("42s", "2m 05s", "1h 02m"), tradotta.
    #[func]
    fn duration(secs: i64) -> GString {
        let tr = |s: &str| TranslationServer::singleton().translate(s).to_string();
        let text = match matchmaking::duration(secs) {
            matchmaking::Duration::Seconds(s) => tr("%ds").replacen("%d", &s.to_string(), 1),
            matchmaking::Duration::Minutes(m, s) => tr("%dm %02ds").replacen("%d", &m.to_string(), 1).replacen("%02d", &format!("{s:02}"), 1),
            matchmaking::Duration::Hours(h, m) => tr("%dh %02dm").replacen("%d", &h.to_string(), 1).replacen("%02d", &format!("{m:02}"), 1),
        };
        GString::from(text.as_str())
    }
}
