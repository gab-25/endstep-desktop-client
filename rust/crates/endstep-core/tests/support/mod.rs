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

use endstep_core::net::http::{HttpRequest, HttpResponse, NetError, Transport};
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;

/// Risposta programmata di `FakeTransport`.
#[derive(Clone)]
pub enum FakeReply {
    Ok(HttpResponse),
    Network,
    /// Non risponde mai (per i timeout).
    Hang,
    /// Risponde dopo `ms` millisecondi.
    Delayed(u64, HttpResponse),
}

pub fn json_reply(status: u16, body: &str) -> FakeReply {
    FakeReply::Ok(HttpResponse {
        status,
        headers: vec![("Content-Type".into(), "application/json".into())],
        body: body.as_bytes().to_vec(),
    })
}

/// Trasporto finto: risponde per percorso (senza query) e registra le richieste.
#[derive(Default, Clone)]
pub struct FakeTransport {
    pub routes: Arc<Mutex<std::collections::HashMap<String, std::collections::VecDeque<FakeReply>>>>,
    pub requests: Arc<Mutex<Vec<HttpRequest>>>,
}

impl FakeTransport {
    pub fn route(&self, path: &str, reply: FakeReply) {
        self.routes.lock().unwrap().entry(path.to_string()).or_default().push_back(reply);
    }

    pub fn requests(&self) -> Vec<HttpRequest> {
        self.requests.lock().unwrap().clone()
    }
}

fn path_of(url: &str) -> String {
    let rest = url.split_once("://").map(|(_, r)| r).unwrap_or(url);
    let path = rest.find('/').map(|i| &rest[i..]).unwrap_or("/");
    path.split(['?', '#']).next().unwrap_or("/").to_string()
}

impl Transport for FakeTransport {
    fn send(&self, req: HttpRequest) -> Pin<Box<dyn Future<Output = Result<HttpResponse, NetError>> + Send + '_>> {
        let path = path_of(&req.url);
        self.requests.lock().unwrap().push(req);
        let reply = {
            let mut routes = self.routes.lock().unwrap();
            match routes.get_mut(&path) {
                Some(q) if q.len() > 1 => q.pop_front(),
                Some(q) => q.front().cloned(),
                None => None,
            }
        };
        Box::pin(async move {
            match reply {
                Some(FakeReply::Ok(r)) => Ok(r),
                Some(FakeReply::Hang) => {
                    std::future::pending::<()>().await;
                    Err(NetError::Network)
                }
                Some(FakeReply::Network) => Err(NetError::Network),
                Some(FakeReply::Delayed(ms, r)) => {
                    tokio::time::sleep(std::time::Duration::from_millis(ms)).await;
                    Ok(r)
                }
                None => Ok(HttpResponse { status: 404, headers: vec![], body: b"not found".to_vec() }),
            }
        })
    }
}
