//! `SettingsStore` del core sopra un oggetto Godot con `get_value`/`set_value` (l'autoload
//! `Settings` o i suoi fake nei test). Solo sul thread principale.

use crate::convert::{json_to_variant, variant_to_json};
use endstep_core::settings::SettingsStore;
use godot::prelude::*;
use serde_json::Value;

pub struct GodotSettings(pub Gd<Object>);

impl GodotSettings {
    /// `None` se l'oggetto non ha i metodi delle impostazioni.
    pub fn wrap(obj: Option<Gd<Object>>, method: &str) -> Option<GodotSettings> {
        obj.filter(|o| o.has_method(method)).map(GodotSettings)
    }
}

impl SettingsStore for GodotSettings {
    fn get(&self, section: &str, key: &str) -> Option<Value> {
        let v = self.0.clone().call("get_value", &[section.to_variant(), key.to_variant()]);
        if v.is_nil() { None } else { Some(variant_to_json(&v)) }
    }

    fn set(&mut self, section: &str, key: &str, value: Value) {
        self.0.call("set_value", &[section.to_variant(), key.to_variant(), json_to_variant(&value)]);
    }
}
