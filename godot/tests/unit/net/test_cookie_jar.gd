extends GutTest


func test_parses_set_cookie_with_attributes() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/api/auth/login",
		PackedStringArray(["Set-Cookie: sid=abc; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=3600"]))
	assert_eq(jar.header_for("https://endstep.cc/api/x"), "sid=abc")


func test_domain_cookie_applies_to_subdomain() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/api/auth/login",
		PackedStringArray(["Set-Cookie: sid=abc; Domain=.endstep.cc; Path=/; Secure"]))
	assert_eq(jar.header_for("https://c1.endstep.cc/ws"), "sid=abc")


func test_host_only_cookie_not_sent_to_subdomain() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	assert_eq(jar.header_for("https://c1.endstep.cc/ws"), "")
	assert_eq(jar.header_for("https://endstep.cc/ws"), "sid=abc")


func test_expired_cookie_is_dropped() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/; Max-Age=0"]))
	assert_eq(jar.header_for("https://endstep.cc/"), "")


func test_secure_cookie_not_sent_over_http() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/; Secure"]))
	assert_eq(jar.header_for("http://endstep.cc/"), "")
	assert_eq(jar.header_for("https://endstep.cc/"), "sid=abc")


func test_save_and_load_roundtrip() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/; Max-Age=3600"]))
	var path := "user://test_cookies.bin"
	jar.save(path)
	var loaded := CookieJar.load(path)
	assert_eq(loaded.header_for("https://endstep.cc/x"), "sid=abc")
	DirAccess.remove_absolute(path)


func test_save_keeps_session_cookies() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=sess; Path=/"]))
	var path := "user://test_cookies_sess.bin"
	jar.save(path)
	assert_eq(CookieJar.load(path).header_for("https://endstep.cc/x"), "sid=sess")
	DirAccess.remove_absolute(path)


func test_expires_epoch_deletes_cookie() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT"]))
	assert_eq(jar.header_for("https://endstep.cc/"), "")
	assert_true(jar.is_empty())


func test_expires_dashed_format() -> void:
	var jar := CookieJar.new()
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	jar.store_from_headers("https://endstep.cc/", PackedStringArray(["Set-Cookie: sid=; Path=/; Expires=Thu, 01-Jan-1970 00:00:00 GMT"]))
	assert_eq(jar.header_for("https://endstep.cc/"), "")


func test_load_undecryptable_file_is_deleted() -> void:
	var path := "user://test_garbage.jar"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("questo non e un file cifrato")
	f.close()
	var jar := CookieJar.load(path)
	assert_true(jar.is_empty())
	assert_false(FileAccess.file_exists(path))
