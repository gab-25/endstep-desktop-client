mod support;

use endstep_core::runtime::{Clock, EventPayload, Runtime, RuntimeConfig};
use std::time::{Duration, Instant};
use support::FakeClock;

fn config() -> RuntimeConfig {
    RuntimeConfig {
        user_dir: std::path::PathBuf::from(env!("CARGO_TARGET_TMPDIR")),
        jar_key: [0u8; 32],
        base_url: "https://endstep.cc".into(),
        user_agent: "EndstepDesktop/test".into(),
    }
}

fn wait_event(rt: &Runtime, timeout: Duration) -> Option<(u64, EventPayload)> {
    let end = Instant::now() + timeout;
    while Instant::now() < end {
        if let Some(e) = rt.try_event() {
            return Some(e);
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    None
}

#[test]
fn spawn_delivers_event() {
    let rt = Runtime::start(config());
    let tx = rt.sender();
    rt.spawn(async move {
        tx.send(7, EventPayload::Test("x".into()));
    });
    let got = wait_event(&rt, Duration::from_secs(1));
    assert_eq!(got, Some((7, EventPayload::Test("x".into()))));
}

#[test]
fn shutdown_with_pending_request_returns_within_2s() {
    let rt = Runtime::start(config());
    rt.spawn(std::future::pending::<()>());
    let t0 = Instant::now();
    rt.shutdown(Duration::from_secs(2));
    assert!(t0.elapsed() < Duration::from_millis(2500));
}

#[test]
fn fake_clock_advances() {
    let c = FakeClock::new(100.0);
    c.advance(5.0);
    assert_eq!(c.monotonic_secs(), 105.0);
}
