//! `MessagesCore`: nucleo di `Messages` (la facciata `messages.gd` resta per il default
//! `resume = {}` di `hello`).

use crate::convert::{dictionary_to_json, json_to_variant};
use endstep_core::protocol::messages;
use godot::prelude::*;

fn dict(v: serde_json::Value) -> VarDictionary {
    json_to_variant(&v).to()
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct MessagesCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl MessagesCore {
    #[func]
    fn encode(kind: GString, payload: VarDictionary) -> GString {
        GString::from(&messages::encode(&kind.to_string(), &dictionary_to_json(&payload)))
    }

    #[func]
    fn to_wire(msg: VarDictionary) -> GString {
        GString::from(&messages::to_wire(&dictionary_to_json(&msg)))
    }

    #[func]
    fn decode(text: GString) -> VarDictionary {
        dict(messages::decode(&text.to_string()))
    }

    #[func]
    fn log_received(prefix: GString, m: VarDictionary, state_info: bool) {
        // Il logger del core va configurato prima (lo fa `Log` al primo uso).
        crate::core::log::logger();
        messages::log_received(&prefix.to_string(), &dictionary_to_json(&m), state_info);
    }

    #[func]
    fn log_summary(m: VarDictionary) -> VarDictionary {
        dict(messages::log_summary(&dictionary_to_json(&m)))
    }

    #[func]
    fn log_summary_types() -> VarArray {
        messages::LOG_SUMMARY_TYPES.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn log_info_types() -> VarArray {
        messages::LOG_INFO_TYPES.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn hello(resume: VarDictionary) -> VarDictionary {
        dict(messages::hello(&dictionary_to_json(&resume)))
    }

    #[func]
    fn game_attach(match_id: GString) -> VarDictionary {
        dict(messages::game_attach(&match_id.to_string()))
    }

    #[func]
    fn attach(ticket: GString, since_seq: i64) -> VarDictionary {
        dict(messages::attach(&ticket.to_string(), since_seq))
    }

    #[func]
    fn lists_interest(lists: Variant) -> VarDictionary {
        dict(messages::lists_interest(&serde_json::Value::Array(crate::convert::array_values(&lists))))
    }

    #[func]
    fn view(name: GString) -> VarDictionary {
        dict(messages::view(&name.to_string()))
    }

    #[func]
    fn game_action(match_id: GString, action: VarDictionary, prompt_version: i64) -> VarDictionary {
        dict(messages::game_action(&match_id.to_string(), &dictionary_to_json(&action), prompt_version))
    }

    #[func]
    fn uuid_v4() -> GString {
        GString::from(&messages::uuid_v4())
    }
}
