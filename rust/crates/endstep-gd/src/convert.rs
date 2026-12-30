//! Conversioni tra `serde_json::Value` (il "Dictionary" del core) e `Variant`.
//!
//! Regola dei numeri, la stessa di `json_util.gd`: un float con parte decimale nulla e modulo
//! entro 2^53 diventa `int`.

use godot::prelude::*;
use serde_json::{Map, Number, Value};

pub fn json_to_variant(v: &Value) -> Variant {
    match v {
        Value::Null => Variant::nil(),
        Value::Bool(b) => b.to_variant(),
        Value::Number(n) => number_to_variant(n),
        Value::String(s) => s.to_variant(),
        Value::Array(items) => {
            let mut arr = VarArray::new();
            for item in items {
                arr.push(&json_to_variant(item));
            }
            arr.to_variant()
        }
        Value::Object(map) => json_object_to_dictionary(map).to_variant(),
    }
}

pub fn json_object_to_dictionary(map: &Map<String, Value>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    for (k, val) in map {
        dict.set(&k.to_variant(), &json_to_variant(val));
    }
    dict
}

/// `Dictionary` da un valore JSON: vuoto se il valore non è un oggetto.
pub fn json_to_dictionary(v: &Value) -> VarDictionary {
    match v {
        Value::Object(map) => json_object_to_dictionary(map),
        _ => VarDictionary::new(),
    }
}

fn number_to_variant(n: &Number) -> Variant {
    if let Some(i) = n.as_i64() {
        return i.to_variant();
    }
    if let Some(u) = n.as_u64() {
        // Oltre i64::MAX: come Godot, resta un float.
        return (u as f64).to_variant();
    }
    let f = n.as_f64().unwrap_or(0.0);
    float_to_variant(f)
}

fn float_to_variant(f: f64) -> Variant {
    if f.is_finite() && f.fract() == 0.0 && f.abs() <= endstep_core::json::MAX_SAFE {
        (f as i64).to_variant()
    } else {
        f.to_variant()
    }
}

pub fn variant_to_json(v: &Variant) -> Value {
    match v.get_type() {
        VariantType::NIL => Value::Null,
        VariantType::BOOL => Value::Bool(v.to::<bool>()),
        VariantType::INT => Value::from(v.to::<i64>()),
        VariantType::FLOAT => {
            let f = v.to::<f64>();
            Number::from_f64(f).map(Value::Number).unwrap_or(Value::Null)
        }
        VariantType::STRING | VariantType::STRING_NAME | VariantType::NODE_PATH => {
            Value::String(v.to_string())
        }
        VariantType::DICTIONARY => dictionary_to_json(&v.to::<VarDictionary>()),
        VariantType::ARRAY => {
            let arr = v.to::<VarArray>();
            Value::Array(arr.iter_shared().map(|item| variant_to_json(&item)).collect())
        }
        VariantType::PACKED_BYTE_ARRAY => {
            let bytes = v.to::<PackedByteArray>();
            Value::Array(bytes.as_slice().iter().map(|b| Value::from(*b)).collect())
        }
        VariantType::PACKED_STRING_ARRAY => {
            let list = v.to::<PackedStringArray>();
            Value::Array(list.as_slice().iter().map(|s| Value::String(s.to_string())).collect())
        }
        VariantType::PACKED_INT32_ARRAY => {
            let list = v.to::<PackedInt32Array>();
            Value::Array(list.as_slice().iter().map(|i| Value::from(*i)).collect())
        }
        VariantType::PACKED_INT64_ARRAY => {
            let list = v.to::<PackedInt64Array>();
            Value::Array(list.as_slice().iter().map(|i| Value::from(*i)).collect())
        }
        VariantType::PACKED_FLOAT32_ARRAY => {
            let list = v.to::<PackedFloat32Array>();
            Value::Array(list.as_slice().iter().map(|f| float_json(*f as f64)).collect())
        }
        VariantType::PACKED_FLOAT64_ARRAY => {
            let list = v.to::<PackedFloat64Array>();
            Value::Array(list.as_slice().iter().map(|f| float_json(*f)).collect())
        }
        _ => Value::String(v.to_string()),
    }
}

fn float_json(f: f64) -> Value {
    Number::from_f64(f).map(Value::Number).unwrap_or(Value::Null)
}

pub fn dictionary_to_json(d: &VarDictionary) -> Value {
    let mut map = Map::new();
    for (k, val) in d.iter_shared() {
        map.insert(k.to_string(), variant_to_json(&val));
    }
    Value::Object(map)
}

/// Elementi di un array, tipizzato o no, senza convertirlo: un parametro `VarArray` di gdext va
/// in panic se GDScript passa un `Array[Deck]`. `[]` se `v` non è un array.
pub fn array_items(v: &Variant) -> Vec<Variant> {
    if v.get_type() != VariantType::ARRAY {
        return Vec::new();
    }
    let n = v.call("size", &[]).try_to::<i64>().unwrap_or(0);
    (0..n).map(|i| v.call("get", &[i.to_variant()])).collect()
}

/// Valori JSON degli elementi di un array, tipizzato o no.
pub fn array_values(v: &Variant) -> Vec<Value> {
    array_items(v).iter().map(variant_to_json).collect()
}
