//! `LoginResult` (sostituisce `login_result.gd`) e `SessionCore`, le decisioni dell'accesso usate
//! dall'autoload `Session` (`session.gd`, che resta GDScript per il raccordo di nodi e segnali).

use crate::convert::{json_to_dictionary, variant_to_json};
use crate::net::api_result::ApiResult;
use endstep_core::services::session::{LoginError, classify_login, reauth_wait, user_from};
use godot::classes::TranslationServer;
use godot::prelude::*;

pub const MSG_WRONG: &str = "Wrong username or password.";
pub const MSG_BANNED: &str = "This account has been banned.";
pub const MSG_NETWORK: &str = "Can't reach Endstep. Check your connection and try again.";
pub const MSG_OTHER: &str = "Login failed. Try again in a moment.";

/// Esito di un tentativo di accesso. `message` è pronto per l'utente.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct LoginResult {
    #[var]
    pub ok: bool,
    #[var]
    pub message: GString,
}

#[godot_api]
impl LoginResult {
    #[func]
    fn success() -> Gd<LoginResult> {
        Gd::from_init_fn(|_| LoginResult { ok: true, message: GString::new() })
    }

    #[func]
    fn failure(msg: GString) -> Gd<LoginResult> {
        Gd::from_init_fn(|_| LoginResult { ok: false, message: msg })
    }
}

fn tr(s: &str) -> String {
    TranslationServer::singleton().translate(s).to_string()
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct SessionCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl SessionCore {
    /// Messaggio per un accesso non riuscito (tradotto).
    #[func]
    fn login_message(r: Gd<ApiResult>) -> GString {
        let r = r.bind();
        let text = match classify_login(&r.error.to_string(), r.status, &variant_to_json(&r.data)) {
            LoginError::Network => tr(MSG_NETWORK),
            LoginError::Wrong => tr(MSG_WRONG),
            LoginError::Banned(reason) if reason.is_empty() => tr(MSG_BANNED),
            LoginError::Banned(reason) => format!("{} {reason}", tr(MSG_BANNED)),
            LoginError::Other => tr(MSG_OTHER),
        };
        GString::from(text.as_str())
    }

    /// L'utente di una risposta riuscita `{user: {...}}`; `{}` se manca.
    #[func]
    fn user_from(r: Gd<ApiResult>) -> VarDictionary {
        let r = r.bind();
        user_from(r.ok, &variant_to_json(&r.data)).map(|u| json_to_dictionary(&u)).unwrap_or_default()
    }

    /// Attesa prima del tentativo `attempt` di recupero dopo 4401.
    #[func]
    fn reauth_wait(backoff: Variant, attempt: i64) -> f64 {
        let b: Vec<f64> = crate::convert::array_items(&backoff).iter().filter_map(|v| v.try_to::<f64>().ok()).collect();
        reauth_wait(&b, attempt.max(0) as usize)
    }

    #[func]
    fn msg_wrong() -> GString {
        GString::from(MSG_WRONG)
    }

    #[func]
    fn msg_banned() -> GString {
        GString::from(MSG_BANNED)
    }

    #[func]
    fn msg_network() -> GString {
        GString::from(MSG_NETWORK)
    }

    #[func]
    fn msg_other() -> GString {
        GString::from(MSG_OTHER)
    }
}
