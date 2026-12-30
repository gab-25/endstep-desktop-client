use crate::protocol::values::{field, int_field, str_field};
use serde_json::{Value, json};

/// Ciò che il server chiede al giocatore.
#[derive(Debug, Clone, PartialEq)]
pub struct PendingAction {
    pub r#type: String,
    pub message: String,
    pub min_count: i64,
    pub max_count: i64,
    pub string_options: Value,
    pub prompt_version: i64,
    pub raw: Value,
}

impl PendingAction {
    pub fn from_value(d: &Value) -> PendingAction {
        let opts = field(d, "stringOptions");
        PendingAction {
            raw: d.clone(),
            r#type: str_field(d, "type"),
            message: str_field(d, "message"),
            min_count: int_field(d, "min"),
            max_count: int_field(d, "max"),
            string_options: if opts.is_array() { opts.clone() } else { json!([]) },
            prompt_version: int_field(d, "promptVersion"),
        }
    }
}
