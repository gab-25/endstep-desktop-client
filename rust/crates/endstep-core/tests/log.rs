use endstep_core::log;
use serde_json::json;

mod support;
use support::tmp_dir;

#[test]
fn line_is_redacted() {
    let line = log::format_line("2026-12-30", "10:00:00", "INFO", "move ecb1.a.b", Some(&json!({"ticket": "est1.abc.def"})));
    assert_eq!(line, r#"2026-12-30 10:00:00 [INFO] move <redacted> {"ticket":"<redacted>"}"#);
}

#[test]
fn line_without_data() {
    assert_eq!(log::format_line("2026-12-30", "10:00:00", "WARN", "x", None), "2026-12-30 10:00:00 [WARN] x");
}

#[test]
fn old_logs_removed() {
    let dir = tmp_dir("rotate");
    let now = 1_800_000_000.0;
    let old = log::date_of_unix(now - 20.0 * 86400.0);
    let fresh = log::date_of_unix(now - 2.0 * 86400.0);
    for n in [format!("endstep-{old}.log"), format!("endstep-{fresh}.log"), "altro.txt".to_string()] {
        std::fs::write(dir.join(n), "x\n").unwrap();
    }
    assert_eq!(log::rotate(&dir, 14, now), 1);
    assert!(!dir.join(format!("endstep-{old}.log")).exists());
    assert!(dir.join(format!("endstep-{fresh}.log")).exists());
    assert!(dir.join("altro.txt").exists());
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn writes_to_daily_file_and_debug_only_when_enabled() {
    let dir = tmp_dir("write");
    let logger = log::Logger::new(dir.clone());
    logger.write("DEBUG", "nascosto", None);
    logger.set_debug(true);
    logger.write("DEBUG", "visibile", Some(&json!({"bearer": "ecb1.x.y"})));
    logger.write("INFO", "info", None);
    let path = dir.join(format!("endstep-{}.log", log::today()));
    let text = std::fs::read_to_string(path).unwrap();
    assert!(!text.contains("nascosto"));
    assert!(text.contains("[DEBUG] visibile"));
    assert!(!text.contains("ecb1.x.y"));
    assert!(text.contains("[INFO] info"));
    std::fs::remove_dir_all(dir).unwrap();
}
