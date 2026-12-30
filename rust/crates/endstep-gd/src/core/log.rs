//! `Log`: log su file `user://logs/endstep-YYYY-MM-DD.log` (sostituisce `log.gd`). Scrive
//! tramite il logger del core, lo stesso usato dalla rete e dai servizi Rust.

use crate::convert::variant_to_json;
use endstep_core::log as core_log;
use godot::classes::{Os, ProjectSettings};
use godot::prelude::*;
use std::path::PathBuf;
use std::sync::Arc;

/// Logger del processo, configurato al primo uso sulla cartella dei dati utente.
pub fn logger() -> Arc<core_log::Logger> {
    if let Some(l) = core_log::global() {
        return l;
    }
    let os = Os::singleton();
    let dir = PathBuf::from(os.get_user_data_dir().to_string()).join("logs");
    let flag = GString::from("--endstep-debug");
    let debug = os.get_cmdline_args().as_slice().contains(&flag)
        || os.get_cmdline_user_args().as_slice().contains(&flag);
    core_log::configure(dir, debug);
    core_log::global().expect("logger configurato")
}

pub fn write(level: &str, msg: &GString, data: &Variant) {
    let json = if data.is_nil() { None } else { Some(variant_to_json(data)) };
    logger().write(level, &msg.to_string(), json.as_ref());
}

/// Nucleo di `Log`: `log.gd` resta come facciata perché `data = null` (default `Variant`) non è
/// esprimibile in gdext.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct LogCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl LogCore {
    /// `level`: DEBUG, INFO, WARN o ERROR.
    #[func]
    fn write(level: GString, msg: GString, data: Variant) {
        write(&level.to_string(), &msg, &data);
    }

    /// Cancella i log più vecchi di `max_age_days` giorni; `dir` vuoto = cartella dei log.
    #[func]
    fn rotate(dir: GString, max_age_days: i64) -> i64 {
        let path = if dir.is_empty() {
            logger().dir().to_path_buf()
        } else {
            PathBuf::from(ProjectSettings::singleton().globalize_path(&dir).to_string())
        };
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);
        core_log::rotate(&path, max_age_days.max(0) as u32, now) as i64
    }

    #[func]
    fn is_debug_enabled() -> bool {
        logger().debug_enabled()
    }

    #[func]
    fn set_debug_enabled(on: bool) {
        logger().set_debug(on);
    }
}
