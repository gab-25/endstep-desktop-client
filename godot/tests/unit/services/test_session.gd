extends GutTest

const JSON_H := ["Content-Type: application/json"]
const USER := '{"access":{},"user":{"id":"1","role":"player","username":"gab"}}'

var server: FakeHttpServer
var session: Node
var jar_path := "user://test_session.jar"


func before_each() -> void:
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	var api := ApiClient.new()
	api.base_url = "http://127.0.0.1:%d" % server.port
	api.user_agent = "EndstepDesktop/9.9"
	session = load("res://src/services/session.gd").new()
	session.api = api
	session.jar_path = jar_path
	session.open_socket = false
	add_child_autofree(session)
	session.add_child(api)
	_rm()


func after_each() -> void:
	_rm()


func _rm() -> void:
	if FileAccess.file_exists(jar_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(jar_path))


func _stored_jar(value := "abc") -> CookieJar:
	var j := CookieJar.new()
	j.store_from_headers(session.api.base_url + "/", PackedStringArray(["Set-Cookie: sid=%s; Path=/; Max-Age=3600" % value]))
	return j


func test_restore_false_without_jar() -> void:
	var ok: bool = await session.restore()
	assert_false(ok)
	assert_eq(server.requests.size(), 0)


func test_restore_true_when_me_ok() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/me", 200, USER, JSON_H)
	var ok: bool = await session.restore()
	assert_true(ok)
	assert_eq(session.user["username"], "gab")
	assert_eq(server.requests[0]["headers"]["cookie"], "sid=abc")


func test_restore_false_when_me_returns_401() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/me", 401, '{"error":"unauthorized"}', JSON_H)
	server.set_route("/api/auth/refresh", 401, "{}", JSON_H)
	var ok: bool = await session.restore()
	assert_false(ok)
	assert_false(FileAccess.file_exists(jar_path))
	assert_true(session.api.jar.is_empty())


func test_login_wrong_password_message() -> void:
	server.set_route("/api/auth/login", 401, '{"error":"invalid"}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_false(r.ok)
	assert_eq(r.message, "Wrong username or password.")


func test_login_banned_message() -> void:
	server.set_route("/api/auth/login", 403, '{"banned":true,"reason":"Spam"}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_false(r.ok)
	assert_eq(r.message, "This account has been banned. Spam")


func test_login_banned_without_reason() -> void:
	server.set_route("/api/auth/login", 403, '{"banned":true}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_eq(r.message, "This account has been banned.")


func test_login_network_message() -> void:
	session.api.base_url = "http://127.0.0.1:1"
	var r: LoginResult = await session.login("gab", "x", true)
	assert_false(r.ok)
	assert_eq(r.message, "Can't reach Endstep. Check your connection and try again.")


func test_login_other_error_message() -> void:
	server.set_route("/api/auth/login", 500, "boom")
	var r: LoginResult = await session.login("gab", "x", true)
	assert_eq(r.message, "Login failed. Try again in a moment.")


func test_login_success_saves_jar_when_remember() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	var r: LoginResult = await session.login("gab", "pw", true)
	assert_true(r.ok)
	assert_eq(session.user["username"], "gab")
	assert_true(FileAccess.file_exists(jar_path))
	assert_eq(server.requests[0]["body"], '{"password":"pw","username":"gab"}')


func test_login_success_does_not_save_jar_without_remember() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	var r: LoginResult = await session.login("gab", "pw", false)
	assert_true(r.ok)
	assert_false(FileAccess.file_exists(jar_path))
	assert_false(session.api.jar.is_empty())


func test_login_guest_saves_jar() -> void:
	server.set_route("/api/auth/guest", 200, USER, JSON_H + ["Set-Cookie: sid=g; Path=/"])
	var r: LoginResult = await session.login_guest()
	assert_true(r.ok)
	assert_true(FileAccess.file_exists(jar_path))


func test_logout_clears_jar() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	server.set_route("/api/auth/logout", 200, "{}", JSON_H)
	await session.login("gab", "pw", true)
	watch_signals(session)
	var before := server.requests.size()
	await session.logout()
	# _leave() subito: la richiesta di logout non viene attesa
	assert_eq(server.requests.size(), before)
	assert_false(FileAccess.file_exists(jar_path))
	assert_true(session.api.jar.is_empty())
	assert_true(session.user.is_empty())
	assert_signal_emitted(session, "signed_out")
	var t := 0.0
	while server.requests.size() == before and t < 3.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_eq(server.requests[before]["path"], "/api/auth/logout")
	assert_eq(server.requests[before]["headers"]["cookie"], "sid=zzz")


func test_logout_response_does_not_touch_new_jar() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=old; Path=/"])
	server.set_route("/api/auth/logout", 200, "{}",
			JSON_H + ["Set-Cookie: sid=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT"])
	server.held["/api/auth/logout"] = true
	await session.login("gab", "pw", true)
	await session.logout()
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=new; Path=/"])
	await session.login("gab", "pw", true)
	var t := 0.0
	while not _requested("/api/auth/logout") and t < 3.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_true(_requested("/api/auth/logout"))
	server.release("/api/auth/logout")
	await get_tree().create_timer(0.5).timeout
	assert_eq(session.api.jar.header_for(session.api.base_url + "/"), "sid=new")
	assert_true(FileAccess.file_exists(jar_path))


## Fix finale: `leaving` arriva prima che il jar cambi, con un client che ha il jar di chi esce;
## il logout parte solo dopo la risposta delle scritture mandate lì.
func test_logout_emits_leaving_before_jar_changes() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	server.set_route("/api/auth/logout", 200, "{}", JSON_H)
	server.set_route("/api/decks/d1", 204, "")
	server.held["/api/decks/d1"] = true
	await session.login("gab", "pw", true)
	var seen := []
	session.leaving.connect(func(c: ApiClient) -> void:
		seen.append(session.user.is_empty())
		c.request(HTTPClient.METHOD_DELETE, "/api/decks/d1"))
	await session.logout()
	assert_eq(seen, [false], "leaving prima di signed_out, una volta")
	var t := 0.0
	while not _requested("/api/decks/d1") and t < 3.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	var del: Array = server.requests.filter(func(r): return r["path"] == "/api/decks/d1")
	assert_eq(del[0]["headers"]["cookie"], "sid=zzz", "il jar di chi esce")
	await get_tree().create_timer(0.3).timeout
	assert_false(_requested("/api/auth/logout"), "il logout aspetta la risposta")
	server.release("/api/decks/d1")
	t = 0.0
	while not _requested("/api/auth/logout") and t < 3.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_true(_requested("/api/auth/logout"))


func _requested(path: String) -> bool:
	for r in server.requests:
		if r["path"] == path:
			return true
	return false


func test_restore_keeps_jar_on_5xx() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/me", 503, "down")
	assert_false(await session.restore())
	assert_true(FileAccess.file_exists(jar_path))


func test_restore_keeps_jar_on_bad_json() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/me", 200, "{oops", JSON_H)
	assert_false(await session.restore())
	assert_true(FileAccess.file_exists(jar_path))


func test_restore_false_when_network_down() -> void:
	_stored_jar().save(jar_path)
	session.api.base_url = "http://127.0.0.1:1"
	assert_false(await session.restore())
	assert_true(FileAccess.file_exists(jar_path))


func test_login_403_generic_is_not_ban() -> void:
	server.set_route("/api/auth/login", 403, '{"message":"Forbidden"}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_eq(r.message, "Login failed. Try again in a moment.")


func test_login_banned_false_is_not_ban() -> void:
	server.set_route("/api/auth/login", 403, '{"banned":false,"reason":"x"}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_eq(r.message, "Login failed. Try again in a moment.")


func test_login_ban_notice_nested() -> void:
	server.set_route("/api/auth/login", 403, '{"error":{"redirect":"/auth/ban-notice?x=1"}}', JSON_H)
	var r: LoginResult = await session.login("gab", "x", true)
	assert_eq(r.message, "This account has been banned.")


func _two_cookie_jar() -> CookieJar:
	var j := CookieJar.new()
	var base: String = session.api.base_url + "/"
	j.store_from_headers(base, PackedStringArray([
		"Set-Cookie: access_token=old; Path=/; Max-Age=3600",
		"Set-Cookie: refresh_token=r1; Path=/api/auth/refresh; Max-Age=600000"]))
	return j


func test_restore_refreshes_expired_access_token() -> void:
	_two_cookie_jar().save(jar_path)
	server.set_route_seq("/api/auth/me", [
		{"status": 401, "headers": JSON_H, "body": "{}"},
		{"status": 200, "headers": JSON_H, "body": USER}])
	server.set_route("/api/auth/refresh", 200, '{"socketTicket":"t"}',
		JSON_H + ["Set-Cookie: access_token=new; Path=/; Max-Age=3600"])
	assert_true(await session.restore())
	assert_eq(server.requests[2]["headers"]["cookie"], "access_token=new")
	var saved := CookieJar.load(jar_path)
	assert_eq(saved.header_for(session.api.base_url + "/api/auth/me"), "access_token=new")


func test_restore_forgets_jar_when_refresh_fails() -> void:
	_two_cookie_jar().save(jar_path)
	server.set_route("/api/auth/me", 401, "{}", JSON_H)
	server.set_route("/api/auth/refresh", 401, "{}", JSON_H)
	assert_false(await session.restore())
	assert_false(FileAccess.file_exists(jar_path))


func test_refresh_sends_cookie_only_to_refresh_path() -> void:
	session.api.jar = _two_cookie_jar()
	server.set_route("/api/auth/me", 200, USER, JSON_H)
	server.set_route("/api/auth/refresh", 200, "{}", JSON_H)
	await session.api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	assert_true(await session.refresh())
	assert_eq(server.requests[0]["headers"]["cookie"], "access_token=old")
	assert_true(server.requests[1]["headers"]["cookie"].contains("refresh_token=r1"))
	assert_false(FileAccess.file_exists(jar_path))


func test_restore_keeps_jar_when_refresh_5xx() -> void:
	_two_cookie_jar().save(jar_path)
	server.set_route("/api/auth/me", 401, "{}", JSON_H)
	server.set_route("/api/auth/refresh", 503, "down")
	assert_false(await session.restore())
	assert_true(FileAccess.file_exists(jar_path))


func test_restore_keeps_jar_when_refresh_bad_json() -> void:
	_two_cookie_jar().save(jar_path)
	server.set_route("/api/auth/me", 401, "{}", JSON_H)
	server.set_route("/api/auth/refresh", 200, "{oops", JSON_H)
	assert_false(await session.restore())
	assert_true(FileAccess.file_exists(jar_path))


# Il fake server non può rifiutare solo /refresh dopo aver risposto a /me: l'errore di rete
# si prova su refresh() direttamente (stesso ramo non-401/403 di restore()).
func test_refresh_network_error_keeps_jar_file() -> void:
	_two_cookie_jar().save(jar_path)
	session.api.base_url = "http://127.0.0.1:1"
	assert_false(await session.refresh())
	assert_true(FileAccess.file_exists(jar_path))
	assert_eq(session._refresh_status, 0)


func test_concurrent_refresh_single_request() -> void:
	server.set_route("/api/auth/refresh", 200, "{}", JSON_H)
	var results := []
	var f := func(): results.append(await session.refresh())
	f.call()
	f.call()
	await wait_until(func(): return results.size() == 2, 3.0)
	assert_eq(results, [true, true])
	assert_eq(server.requests.size(), 1)


## Il jar di una sessione ricordata si salva a ogni cookie cambiato, non solo dopo refresh e /me.
func test_jar_saved_when_cookie_changes_outside_refresh() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	server.set_route("/api/decks", 200, "[]", JSON_H + ["Set-Cookie: sid=rotated; Path=/"])
	assert_true((await session.login("gab", "pw", true)).ok)
	await session.api.request(HTTPClient.METHOD_GET, "/api/decks")
	assert_eq(CookieJar.load(jar_path).header_for(session.api.base_url + "/"), "sid=rotated")


func test_jar_not_saved_when_session_not_remembered() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	server.set_route("/api/decks", 200, "[]", JSON_H + ["Set-Cookie: sid=rotated; Path=/"])
	assert_true((await session.login("gab", "pw", false)).ok)
	await session.api.request(HTTPClient.METHOD_GET, "/api/decks")
	assert_false(FileAccess.file_exists(jar_path))
	assert_eq(session.api.jar.header_for(session.api.base_url + "/"), "sid=rotated")


## Dopo il ripristino da disco la sessione è ricordata: un cookie nuovo si salva.
func test_jar_saved_after_restore_when_cookie_changes() -> void:
	_stored_jar().save(jar_path)
	server.set_route("/api/auth/me", 200, USER, JSON_H)
	server.set_route("/api/decks", 200, "[]", JSON_H + ["Set-Cookie: sid=later; Path=/"])
	assert_true(await session.restore())
	await session.api.request(HTTPClient.METHOD_GET, "/api/decks")
	assert_eq(CookieJar.load(jar_path).header_for(session.api.base_url + "/"), "sid=later")


## Dopo l'uscita il vecchio jar non scrive più sul file.
func test_old_jar_does_not_save_after_logout() -> void:
	server.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])
	server.set_route("/api/auth/logout", 200, "{}", JSON_H)
	assert_true((await session.login("gab", "pw", true)).ok)
	var old: CookieJar = session.api.jar
	await session.logout()
	old.store_from_headers(session.api.base_url + "/", PackedStringArray(["Set-Cookie: sid=ghost; Path=/"]))
	assert_false(FileAccess.file_exists(jar_path))
