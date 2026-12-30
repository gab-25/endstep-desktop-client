//! Conversioni tra `serde_json::Value` (il "Dictionary" del core) e `Variant`.
//!
//! Regola dei numeri, la stessa di `json_util.gd`: un float con parte decimale nulla e modulo
//! entro 2^53 diventa `int`.

use godot::prelude::*;
use serde_json::{Map, Number, Value};

/// `Value` → `Variant` con una sola chiamata al motore: il valore si codifica nel formato binario
/// di Godot e lo decodifica `bytes_to_var` (nativo). Visitare l'albero con le API di gdext costava
/// migliaia di chiamate FFI per uno stato di partita.
pub fn json_to_variant(v: &Value) -> Variant {
    let mut buf = Vec::with_capacity(256);
    encode(v, &mut buf);
    godot::global::bytes_to_var(&PackedByteArray::from(buf.as_slice()))
}

/// Formato binario di Godot 4 (`marshalls.cpp`) per i tipi JSON.
fn encode(v: &Value, out: &mut Vec<u8>) {
    const NIL: u32 = 0;
    const BOOL: u32 = 1;
    const INT: u32 = 2;
    const FLOAT: u32 = 3;
    const STRING: u32 = 4;
    const DICTIONARY: u32 = 27;
    const ARRAY: u32 = 28;
    const FLAG_64: u32 = 1 << 16;
    let put32 = |out: &mut Vec<u8>, x: u32| out.extend_from_slice(&x.to_le_bytes());
    let int = |out: &mut Vec<u8>, i: i64| {
        if i32::try_from(i).is_ok() {
            out.extend_from_slice(&INT.to_le_bytes());
            out.extend_from_slice(&(i as i32).to_le_bytes());
        } else {
            out.extend_from_slice(&(INT | FLAG_64).to_le_bytes());
            out.extend_from_slice(&i.to_le_bytes());
        }
    };
    match v {
        Value::Null => put32(out, NIL),
        Value::Bool(b) => {
            put32(out, BOOL);
            put32(out, u32::from(*b));
        }
        Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                int(out, i);
            } else {
                let f = n.as_f64().unwrap_or(0.0);
                if f.is_finite() && f.fract() == 0.0 && f.abs() <= endstep_core::json::MAX_SAFE {
                    int(out, f as i64);
                } else {
                    put32(out, FLOAT | FLAG_64);
                    out.extend_from_slice(&f.to_le_bytes());
                }
            }
        }
        Value::String(s) => {
            put32(out, STRING);
            put32(out, s.len() as u32);
            out.extend_from_slice(s.as_bytes());
            while !out.len().is_multiple_of(4) {
                out.push(0);
            }
        }
        Value::Array(items) => {
            put32(out, ARRAY);
            put32(out, items.len() as u32);
            for item in items {
                encode(item, out);
            }
        }
        Value::Object(map) => {
            put32(out, DICTIONARY);
            put32(out, map.len() as u32);
            for (k, val) in map {
                encode(&Value::String(k.clone()), out);
                encode(val, out);
            }
        }
    }
}

pub fn json_object_to_dictionary(map: &Map<String, Value>) -> VarDictionary {
    json_to_variant(&Value::Object(map.clone())).try_to::<VarDictionary>().unwrap_or_default()
}

/// `Dictionary` da un valore JSON: vuoto se il valore non è un oggetto.
pub fn json_to_dictionary(v: &Value) -> VarDictionary {
    match v {
        Value::Object(map) => json_object_to_dictionary(map),
        _ => VarDictionary::new(),
    }
}

/// `Variant` → `Value`, visitando l'albero (misurato più veloce di `JSON.stringify` nativo più
/// serde). Va evitata sui percorsi caldi con stati interi: lì si lavora sui tipi Godot.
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
        VariantType::DICTIONARY => {
            let d = v.to::<VarDictionary>();
            let mut map = Map::new();
            for (k, val) in d.iter_shared() {
                map.insert(k.to_string(), variant_to_json(&val));
            }
            Value::Object(map)
        }
        VariantType::ARRAY => array_items(v).iter().map(variant_to_json).collect::<Vec<_>>().into(),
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
    variant_to_json(&d.to_variant())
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
