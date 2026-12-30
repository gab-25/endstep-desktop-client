//! `Redact`: oscuramento dei segreti (sostituisce `redact.gd`). Lavora direttamente sui
//! `Variant`, così i valori non stringa (oggetti, vettori) restano quelli di prima.

use endstep_core::redact;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Redact {
    base: Base<RefCounted>,
}

pub fn redact_variant(v: &Variant) -> Variant {
    match v.get_type() {
        VariantType::DICTIONARY => {
            let src = v.to::<VarDictionary>();
            let mut out = VarDictionary::new();
            for (k, val) in src.iter_shared() {
                let red = if redact::is_secret_key(&k.to_string()) {
                    redact::MARK.to_variant()
                } else {
                    redact_variant(&val)
                };
                out.set(&k, &red);
            }
            out.to_variant()
        }
        VariantType::ARRAY => {
            let src = v.to::<VarArray>();
            let mut out = VarArray::new();
            for item in src.iter_shared() {
                out.push(&redact_variant(&item));
            }
            out.to_variant()
        }
        VariantType::PACKED_STRING_ARRAY => {
            let src = v.to::<PackedStringArray>();
            let mut out = PackedStringArray::new();
            for s in src.as_slice() {
                out.push(&GString::from(&redact::text(&s.to_string())));
            }
            out.to_variant()
        }
        VariantType::STRING => redact::text(&v.to::<GString>().to_string()).to_variant(),
        _ => v.clone(),
    }
}

#[godot_api]
impl Redact {
    #[func]
    fn value(v: Variant) -> Variant {
        redact_variant(&v)
    }

    #[func]
    fn text(s: GString) -> GString {
        GString::from(&redact::text(&s.to_string()))
    }

    #[func]
    fn url(u: GString) -> GString {
        GString::from(&redact::url(&u.to_string()))
    }

    /// Era la costante `MARK`.
    #[func]
    fn mark() -> GString {
        GString::from(redact::MARK)
    }

    /// Era la costante `SECRET_KEYS`.
    #[func]
    fn secret_keys() -> PackedStringArray {
        redact::SECRET_KEYS.iter().map(|k| GString::from(*k)).collect()
    }
}
