use crate::protocol::values::{str_field, to_int};
use serde_json::{Map, Value, json};

/// Carta di un deck: `{name, quantity, setCode?, collectorNumber?}`.
#[derive(Debug, Clone, PartialEq)]
pub struct DeckCard {
    pub name: String,
    pub count: i64,
    pub set_code: String,
    pub collector_number: String,
    pub raw: Value,
}

impl Default for DeckCard {
    fn default() -> Self {
        DeckCard { name: String::new(), count: 1, set_code: String::new(), collector_number: String::new(), raw: json!({}) }
    }
}

impl DeckCard {
    pub fn from_value(d: &Value) -> DeckCard {
        let count = match d.get("quantity") {
            Some(q) => to_int(q, 1),
            None => 1,
        };
        DeckCard {
            raw: d.clone(),
            name: str_field(d, "name"),
            count,
            set_code: str_field(d, "setCode").to_lowercase(),
            collector_number: str_field(d, "collectorNumber"),
        }
    }

    /// Elenco da un array del server; voci non oggetto o senza nome scartate.
    pub fn list_from(v: &Value) -> Vec<DeckCard> {
        match v {
            Value::Array(items) => items
                .iter()
                .filter(|e| e.is_object())
                .map(DeckCard::from_value)
                .filter(|c| !c.name.is_empty())
                .collect(),
            _ => Vec::new(),
        }
    }

    /// Stampa scelta `"<set>:<numero>"` (set minuscolo), "" se il deck non ne sceglie una.
    pub fn printing(&self) -> String {
        if self.set_code.is_empty() || self.collector_number.is_empty() {
            String::new()
        } else {
            format!("{}:{}", self.set_code, self.collector_number)
        }
    }

    pub fn set_printing(&mut self, value: &str) {
        match value.find(':') {
            Some(i) if i > 0 && i < value.len() - 1 => {
                self.set_code = value[..i].to_lowercase();
                self.collector_number = value[i + 1..].to_string();
            }
            _ => {
                self.set_code.clear();
                self.collector_number.clear();
            }
        }
    }

    /// Forma del server per `POST`/`PUT`: la stampa solo se scelta.
    pub fn to_value(&self) -> Value {
        let mut d = Map::new();
        d.insert("name".into(), json!(self.name));
        d.insert("quantity".into(), json!(self.count));
        if !self.printing().is_empty() {
            d.insert("setCode".into(), json!(self.set_code));
            d.insert("collectorNumber".into(), json!(self.collector_number));
        }
        Value::Object(d)
    }
}

/// Legge `name` da una voce `{name, quantity}` (comandanti).
pub(crate) fn entry_name(v: &Value) -> String {
    str_field(v, "name")
}

/// `d.has(key)`: la chiave c'è, anche con valore null.
pub(crate) fn has_field(v: &Value, key: &str) -> bool {
    v.get(key).is_some()
}
