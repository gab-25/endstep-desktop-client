//! Log su file `<dir>/endstep-YYYY-MM-DD.log` (data locale), come `log.gd`. Il dato allegato
//! passa sempre da `redact::value`. Non fallisce mai: se il file non si apre, la riga si perde.

use crate::redact;
use chrono::{Local, NaiveDate, TimeZone};
use serde_json::Value;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

pub const MAX_AGE_DAYS: u32 = 14;

pub struct Logger {
    dir: PathBuf,
    debug: AtomicBool,
    rotated: AtomicBool,
    file_lock: Mutex<()>,
}

impl Logger {
    pub fn new(dir: PathBuf) -> Logger {
        Logger { dir, debug: AtomicBool::new(false), rotated: AtomicBool::new(false), file_lock: Mutex::new(()) }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn set_debug(&self, on: bool) {
        self.debug.store(on, Ordering::Relaxed);
    }

    pub fn debug_enabled(&self) -> bool {
        self.debug.load(Ordering::Relaxed)
    }

    /// `level` è `DEBUG`, `INFO`, `WARN` o `ERROR`; `DEBUG` si scrive solo se attivo.
    pub fn write(&self, level: &str, msg: &str, data: Option<&Value>) {
        if level == "DEBUG" && !self.debug_enabled() {
            return;
        }
        let now = Local::now();
        let date = now.format("%Y-%m-%d").to_string();
        let line = format_line(&date, &now.format("%H:%M:%S").to_string(), level, msg, data);
        let _guard = self.file_lock.lock().unwrap_or_else(|e| e.into_inner());
        if std::fs::create_dir_all(&self.dir).is_err() {
            return;
        }
        if !self.rotated.swap(true, Ordering::Relaxed) {
            rotate(&self.dir, MAX_AGE_DAYS, unix_now());
        }
        let path = self.dir.join(format!("endstep-{date}.log"));
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
            let _ = writeln!(f, "{line}");
        }
    }
}

pub fn format_line(date: &str, time: &str, level: &str, msg: &str, data: Option<&Value>) -> String {
    let mut line = format!("{date} {time} [{level}] {}", redact::text(msg));
    if let Some(d) = data {
        if !d.is_null() {
            line.push(' ');
            line.push_str(&serde_json::to_string(&redact::value(d)).unwrap_or_default());
        }
    }
    line
}

/// Cancella i file `endstep-YYYY-MM-DD.log` più vecchi di `max_age_days` giorni rispetto a
/// `now_unix`. Restituisce quanti ne ha cancellati.
pub fn rotate(dir: &Path, max_age_days: u32, now_unix: f64) -> usize {
    let Ok(entries) = std::fs::read_dir(dir) else { return 0 };
    let limit = now_unix - f64::from(max_age_days) * 86400.0;
    let mut removed = 0;
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(date) = name.strip_prefix("endstep-").and_then(|n| n.strip_suffix(".log")) else { continue };
        if date.len() != 10 {
            continue;
        }
        let Ok(day) = NaiveDate::parse_from_str(date, "%Y-%m-%d") else { continue };
        // Come Time.get_unix_time_from_datetime_string: mezzanotte UTC del giorno.
        let ts = day.and_hms_opt(0, 0, 0).map(|d| d.and_utc().timestamp() as f64).unwrap_or(0.0);
        if ts > 0.0 && ts < limit && std::fs::remove_file(entry.path()).is_ok() {
            removed += 1;
        }
    }
    removed
}

/// Data locale `YYYY-MM-DD` di un istante Unix.
pub fn date_of_unix(unix: f64) -> String {
    Local
        .timestamp_opt(unix as i64, 0)
        .single()
        .map(|d| d.format("%Y-%m-%d").to_string())
        .unwrap_or_default()
}

pub fn today() -> String {
    Local::now().format("%Y-%m-%d").to_string()
}

fn unix_now() -> f64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

static GLOBAL: Mutex<Option<std::sync::Arc<Logger>>> = Mutex::new(None);

/// Logger del processo; finché non è configurato le righe si perdono.
pub fn configure(dir: PathBuf, debug: bool) {
    let logger = Logger::new(dir);
    logger.set_debug(debug);
    *GLOBAL.lock().unwrap_or_else(|e| e.into_inner()) = Some(std::sync::Arc::new(logger));
}

pub fn global() -> Option<std::sync::Arc<Logger>> {
    GLOBAL.lock().unwrap_or_else(|e| e.into_inner()).clone()
}

fn emit(level: &str, msg: &str, data: Option<&Value>) {
    if let Some(l) = global() {
        l.write(level, msg, data);
    }
}

pub fn debug(msg: &str, data: Option<&Value>) {
    emit("DEBUG", msg, data);
}

pub fn info(msg: &str, data: Option<&Value>) {
    emit("INFO", msg, data);
}

pub fn warn(msg: &str, data: Option<&Value>) {
    emit("WARN", msg, data);
}

pub fn error(msg: &str, data: Option<&Value>) {
    emit("ERROR", msg, data);
}
