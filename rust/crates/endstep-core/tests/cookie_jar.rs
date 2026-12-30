mod support;

use endstep_core::net::cookie_jar::{CookieJar, parse_url};

const NOW: f64 = 1_800_000_000.0;

fn jar_with(url: &str, lines: &[&str]) -> CookieJar {
    let mut j = CookieJar::default();
    j.store_from_headers(url, &lines.iter().map(|l| l.to_string()).collect::<Vec<_>>(), NOW);
    j
}

#[test]
fn parse_url_parts() {
    let u = parse_url("https://C1.Endstep.cc:8443/api/x?y=1#z");
    assert_eq!((u.scheme.as_str(), u.host.as_str(), u.port, u.path.as_str()), ("https", "c1.endstep.cc", 8443, "/api/x"));
    let u = parse_url("http://127.0.0.1");
    assert_eq!((u.port, u.path.as_str()), (80, "/"));
}

#[test]
fn parses_set_cookie_with_attributes() {
    let j = jar_with("https://endstep.cc/api/auth/login", &["Set-Cookie: sid=abc; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=3600"]);
    assert_eq!(j.header_for("https://endstep.cc/api/x", NOW), "sid=abc");
}

#[test]
fn domain_cookie_applies_to_subdomain() {
    let j = jar_with("https://endstep.cc/api/auth/login", &["Set-Cookie: sid=abc; Domain=.endstep.cc; Path=/; Secure"]);
    assert_eq!(j.header_for("https://c1.endstep.cc/ws", NOW), "sid=abc");
}

#[test]
fn foreign_domain_rejected() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Domain=evil.com; Path=/"]);
    assert!(j.is_empty());
}

#[test]
fn host_only_cookie_not_sent_to_subdomain() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/"]);
    assert_eq!(j.header_for("https://c1.endstep.cc/ws", NOW), "");
    assert_eq!(j.header_for("https://endstep.cc/ws", NOW), "sid=abc");
}

#[test]
fn expired_cookie_is_dropped() {
    let mut j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/"]);
    j.store_from_headers("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Max-Age=0".into()], NOW);
    assert_eq!(j.header_for("https://endstep.cc/", NOW), "");
}

#[test]
fn max_age_expires_with_time() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Max-Age=10"]);
    assert_eq!(j.header_for("https://endstep.cc/", NOW + 5.0), "sid=abc");
    assert_eq!(j.header_for("https://endstep.cc/", NOW + 11.0), "");
}

#[test]
fn secure_cookie_not_sent_over_http() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Secure"]);
    assert_eq!(j.header_for("http://endstep.cc/", NOW), "");
    assert_eq!(j.header_for("https://endstep.cc/", NOW), "sid=abc");
}

#[test]
fn longer_paths_first_and_path_match() {
    let j = jar_with("https://endstep.cc/api/auth/x", &["Set-Cookie: a=1; Path=/", "Set-Cookie: b=2; Path=/api/auth"]);
    assert_eq!(j.header_for("https://endstep.cc/api/auth/refresh", NOW), "b=2; a=1");
    assert_eq!(j.header_for("https://endstep.cc/api/authx", NOW), "a=1");
    let d = jar_with("https://endstep.cc/api/auth/login", &["Set-Cookie: c=3"]);
    assert_eq!(d.header_for("https://endstep.cc/api/auth/x", NOW), "c=3", "path di default = cartella della richiesta");
    assert_eq!(d.header_for("https://endstep.cc/api/x", NOW), "");
}

#[test]
fn expires_epoch_and_dashed_format_delete() {
    for date in ["Thu, 01 Jan 1970 00:00:00 GMT", "Thu, 01-Jan-1970 00:00:00 GMT", "Thu, 01-Jan-70 00:00:00 GMT"] {
        let mut j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/"]);
        j.store_from_headers("https://endstep.cc/", &[format!("Set-Cookie: sid=; Path=/; Expires={date}")], NOW);
        assert!(j.is_empty(), "{date}");
    }
}

#[test]
fn future_expires_kept_and_invalid_ignored() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Expires=Wed, 21 Oct 2099 07:28:00 GMT"]);
    assert_eq!(j.header_for("https://endstep.cc/", NOW), "sid=abc");
    let k = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Expires=boh"]);
    assert_eq!(k.header_for("https://endstep.cc/", NOW), "sid=abc", "data non valida: cookie di sessione");
}

#[test]
fn changed_on_add_change_and_delete() {
    let mut j = CookieJar::default();
    let h = |s: &str| vec![s.to_string()];
    assert!(j.store_from_headers("https://endstep.cc/", &h("Set-Cookie: sid=a; Path=/"), NOW));
    assert!(j.store_from_headers("https://endstep.cc/", &h("Set-Cookie: sid=b; Path=/"), NOW));
    assert!(j.store_from_headers("https://endstep.cc/", &h("Set-Cookie: sid=; Path=/; Max-Age=0"), NOW));
    assert!(!j.store_from_headers("https://endstep.cc/", &h("Set-Cookie: sid=; Path=/; Max-Age=0"), NOW));
    assert!(!j.store_from_headers("https://endstep.cc/", &h("Content-Type: text/plain"), NOW));
}

#[test]
fn not_changed_for_identical_cookie_with_slack() {
    let mut j = CookieJar::default();
    let h = vec!["Set-Cookie: sid=a; Path=/; Secure; HttpOnly".to_string(), "Set-Cookie: rt=r; Path=/api/auth/refresh; Max-Age=600000".to_string()];
    j.store_from_headers("https://endstep.cc/", &h, NOW);
    assert!(!j.store_from_headers("https://endstep.cc/", &h, NOW + 30.0));
    let h2 = vec![h[0].clone(), "Set-Cookie: rt=r2; Path=/api/auth/refresh; Max-Age=600000".to_string()];
    assert!(j.store_from_headers("https://endstep.cc/", &h2, NOW));
}

#[test]
fn save_and_load_roundtrip_encrypted() {
    let dir = support::tmp_dir("jar");
    let key = [7u8; 32];
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Max-Age=3600", "Set-Cookie: s=sess; Path=/"]);
    let path = dir.join("session.jar");
    j.save(&path, &key, NOW).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    assert!(!String::from_utf8_lossy(&bytes).contains("abc"), "il file è cifrato");
    let loaded = CookieJar::load(&path, &key, NOW);
    assert_eq!(loaded.header_for("https://endstep.cc/x", NOW), "sid=abc; s=sess");
}

#[test]
fn load_undecryptable_or_wrong_key_deletes_file() {
    let dir = support::tmp_dir("jar-bad");
    let path = dir.join("garbage.jar");
    std::fs::write(&path, "questo non e un file cifrato").unwrap();
    assert!(CookieJar::load(&path, &[1u8; 32], NOW).is_empty());
    assert!(!path.exists());
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/"]);
    j.save(&path, &[1u8; 32], NOW).unwrap();
    assert!(CookieJar::load(&path, &[2u8; 32], NOW).is_empty());
    assert!(!path.exists());
    assert!(CookieJar::load(&dir.join("missing.jar"), &[1u8; 32], NOW).is_empty());
}

#[test]
fn non_ascii_expires_does_not_panic() {
    let j = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Expires=Wed, 21 O\u{FFFD} 2015 07:28:00 GMT"]);
    assert_eq!(j.header_for("https://endstep.cc/", NOW), "sid=abc", "data illeggibile: cookie di sessione");
    let k = jar_with("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/; Expires=Wed, 21-Öc-2015 07:28:00 GMT"]);
    assert_eq!(k.header_for("https://endstep.cc/", NOW), "sid=abc");
}
