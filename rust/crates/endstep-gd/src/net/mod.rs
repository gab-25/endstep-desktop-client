pub mod api_client;
pub mod api_errors;
pub mod api_result;
pub mod cell_api;
pub mod cookie_jar;
pub mod endstep_socket;
pub mod game_socket;
pub mod socket_io;

use endstep_core::net::http::ReqwestTransport;
use std::sync::{Arc, OnceLock};

/// Trasporto HTTP condiviso (un pool di connessioni per tutto il processo).
pub fn transport() -> Arc<ReqwestTransport> {
    static T: OnceLock<Arc<ReqwestTransport>> = OnceLock::new();
    T.get_or_init(|| Arc::new(ReqwestTransport::default())).clone()
}

pub fn unix_now() -> f64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}
