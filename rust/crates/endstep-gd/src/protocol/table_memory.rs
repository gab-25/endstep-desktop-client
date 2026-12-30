//! `TableMemoryCore`: nucleo di `TableMemory` (la facciata `table_memory.gd` resta per le
//! costanti lette fuori dal modulo, come `TableMemory.SPECIAL_GAMES`).

use crate::convert::{dictionary_to_json, json_to_variant, variant_to_json};
use crate::settings::GodotSettings;
use endstep_core::protocol::table_memory as core;
use endstep_core::settings::SettingsStore;
use godot::prelude::*;

fn dict(v: serde_json::Value) -> VarDictionary {
    json_to_variant(&v).to()
}

fn pairs(table: &[(&str, &str)]) -> VarDictionary {
    let mut d = VarDictionary::new();
    for (k, v) in table {
        d.set(*k, *v);
    }
    d
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct TableMemoryCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl TableMemoryCore {
    #[func]
    fn section() -> GString {
        GString::from(core::SECTION)
    }

    #[func]
    fn kind_keys() -> VarDictionary {
        pairs(&core::KIND_KEYS)
    }

    #[func]
    fn special_games() -> VarDictionary {
        pairs(&core::SPECIAL_GAMES)
    }

    #[func]
    fn bucket_games() -> VarArray {
        core::BUCKET_GAMES.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn types() -> VarDictionary {
        pairs(&core::TYPES)
    }

    #[func]
    fn remembered() -> VarArray {
        core::REMEMBERED.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn bucket_of(format: GString) -> GString {
        GString::from(&core::bucket_of(&format.to_string()))
    }

    #[func]
    fn game_key(bucket: GString, format_id: GString) -> GString {
        GString::from(&core::game_key(&bucket.to_string(), &format_id.to_string()))
    }

    #[func]
    fn key_of(config: VarDictionary) -> GString {
        GString::from(&core::key_of(&dictionary_to_json(&config)))
    }

    #[func]
    fn from_config(config: VarDictionary) -> VarDictionary {
        dict(core::from_config(&dictionary_to_json(&config)))
    }

    #[func]
    fn clean(raw: Variant) -> VarDictionary {
        dict(core::clean(&variant_to_json(&raw)))
    }

    #[func]
    fn config_for(kind: GString, memory: VarDictionary) -> VarDictionary {
        dict(core::config_for(&kind.to_string(), &dictionary_to_json(&memory)))
    }

    #[func]
    fn read(settings: Option<Gd<Object>>, kind: GString) -> VarDictionary {
        let s = GodotSettings::wrap(settings, "get_value");
        dict(core::read(s.as_ref().map(|s| s as &dyn SettingsStore), &kind.to_string()))
    }

    #[func]
    fn remember(settings: Option<Gd<Object>>, config: VarDictionary) {
        let mut s = GodotSettings::wrap(settings, "set_value");
        core::remember(s.as_mut().map(|s| s as &mut dyn SettingsStore), &dictionary_to_json(&config));
    }
}
