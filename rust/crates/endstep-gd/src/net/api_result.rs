//! `ApiResult` (sostituisce `api_result.gd`). `error`: "" | "network" | "http" | "bad_json".

use crate::convert::json_to_variant;
use endstep_core::net::api_client::ApiOutcome;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct ApiResult {
    #[var]
    pub ok: bool,
    #[var]
    pub status: i64,
    #[var]
    pub data: Variant,
    #[var]
    pub error: GString,
    /// Corpo grezzo, per le risposte binarie (file replay); `data` lo legge come testo.
    #[var]
    pub raw: PackedByteArray,
}

impl ApiResult {
    pub fn from_outcome(o: &ApiOutcome) -> Gd<ApiResult> {
        Gd::from_init_fn(|_| ApiResult {
            ok: o.ok,
            status: o.status,
            data: json_to_variant(&o.data),
            error: GString::from(o.error.as_str()),
            raw: PackedByteArray::from(o.raw.as_slice()),
        })
    }
}
