//! Fake e utilità comuni ai test del core.
#![allow(dead_code)]

use endstep_core::runtime::Clock;
use std::sync::Mutex;

/// Orologio manuale: parte da `start` e avanza solo con `advance`.
pub struct FakeClock {
    now: Mutex<f64>,
    unix: Mutex<f64>,
}

impl FakeClock {
    pub fn new(start: f64) -> Self {
        FakeClock { now: Mutex::new(start), unix: Mutex::new(1_800_000_000.0) }
    }

    pub fn advance(&self, secs: f64) {
        *self.now.lock().unwrap() += secs;
        *self.unix.lock().unwrap() += secs;
    }
}

impl Clock for FakeClock {
    fn monotonic_secs(&self) -> f64 {
        *self.now.lock().unwrap()
    }

    fn unix_secs(&self) -> f64 {
        *self.unix.lock().unwrap()
    }
}

/// Percorso di una fixture di `godot/tests/fixtures/`.
pub fn fixture_path(path: &str) -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../godot/tests/fixtures").join(path)
}

pub fn fixture(path: &str) -> String {
    std::fs::read_to_string(fixture_path(path)).expect("fixture")
}

pub fn fixture_bytes(path: &str) -> Vec<u8> {
    std::fs::read(fixture_path(path)).expect("fixture")
}

/// Cartella vuota dentro `target/tmp` (mai fuori dal progetto).
pub fn tmp_dir(name: &str) -> std::path::PathBuf {
    let d = std::path::Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    d
}

/// Impostazioni in memoria per i test di `SettingsStore`.
#[derive(Default)]
pub struct MemSettings {
    pub values: std::collections::HashMap<(String, String), serde_json::Value>,
}

impl endstep_core::settings::SettingsStore for MemSettings {
    fn get(&self, section: &str, key: &str) -> Option<serde_json::Value> {
        self.values.get(&(section.to_string(), key.to_string())).cloned()
    }

    fn set(&mut self, section: &str, key: &str, value: serde_json::Value) {
        self.values.insert((section.to_string(), key.to_string()), value);
    }
}
