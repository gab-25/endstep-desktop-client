//! Accesso alle impostazioni locali, che restano nell'autoload GDScript `Settings`.

use serde_json::Value;

pub trait SettingsStore {
    fn get(&self, section: &str, key: &str) -> Option<Value>;
    fn set(&mut self, section: &str, key: &str, value: Value);
}
