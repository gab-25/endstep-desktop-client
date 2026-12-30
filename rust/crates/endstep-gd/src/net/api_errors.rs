//! `ApiErrors` (sostituisce `api_errors.gd`): testo degli errori REST per la riga di stato.

use super::api_result::ApiResult;
use crate::convert::variant_to_json;
use endstep_core::net::api_errors::{Described, describe};
use godot::classes::TranslationServer;
use godot::prelude::*;

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct ApiErrors {
    base: Base<RefCounted>,
}

/// Testo di `ApiErrors.describe` (anche per Rust).
pub fn describe_text(what: &str, r: &Gd<ApiResult>) -> String {
    let r = r.bind();
    let what = what.to_string();
    match describe(&r.error.to_string(), r.status, &variant_to_json(&r.data)) {
            Described::Network => format!("{what}{}", tr(": can't reach Endstep.")),
            Described::Text(t) => tr("%s: %s").replacen("%s", &what, 1).replacen("%s", &t, 1),
            Described::Status { status, code } => {
                let suffix = if code.is_empty() { String::new() } else { format!(": {code}") };
                tr("%s (error %d%s).").replacen("%s", &what, 1).replacen("%d", &status.to_string(), 1).replacen("%s", &suffix, 1)
            }
    }
}

#[godot_api]
impl ApiErrors {
    #[func]
    fn describe(what: GString, r: Gd<ApiResult>) -> GString {
        GString::from(describe_text(&what.to_string(), &r).as_str())
    }
}
