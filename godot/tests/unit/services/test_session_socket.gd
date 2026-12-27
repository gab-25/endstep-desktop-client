extends GutTest
## Integrazione Session <-> EndstepSocket con server WebSocket e HTTP finti.

const JSON_H := ["Content-Type: application/json"]
const USER := '{"access":{},"user":{"id":"1","role":"player","username":"gab"}}'

var http: FakeHttpServer
var gateway: FakeWsServer
var cell: FakeWsServer
var session: Node
var jar_path := "user://test_session_socket.jar"


func before_each() -> void:
	http = FakeHttpServer.new()
	gateway = FakeWsServer.new()
	cell = FakeWsServer.new()
	add_child_autofree(http)
	add_child_autofree(gateway)
	add_child_autofree(cell)
	http.start()
	gateway.start()
	cell.start()
	gateway.replies["HELLO"] = [JSON.stringify({"type": "MOVE", "payload": {"to": "c1", "cell": "c1", "host": cell.host(), "origin": cell.origin(), "ticket": "tk1"}})]
	cell.replies["HELLO"] = [
		JSON.stringify({"type": "REAUTH_OK", "payload": {"expiresAt": 1, "cellCredential": {"cell": "c1", "origin": cell.origin(), "bearer": "ecb1.test.token"}}}),
		JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}}),
	]
	var api := ApiClient.new()
	api.base_url = http.url()
	api.user_agent = "EndstepDesktop/9.9"
	session = load("res://src/services/session.gd").new()
	session.api = api
	session.jar_path = jar_path
	session.open_socket = true
	session.socket_base_url = gateway.origin()
	session.socket_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}
	session.socket_backoff = [0.1]
	session.reauth_backoff = [0.1]
	add_child_autofree(session)
	session.add_child(api)
	_rm()
	http.set_route("/api/auth/login", 200, USER, JSON_H + ["Set-Cookie: sid=zzz; Path=/"])


func after_each() -> void:
	_rm()


func _rm() -> void:
	if FileAccess.file_exists(jar_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(jar_path))


func _wait_hello(n: int, secs: float = 5.0) -> bool:
	var t := 0.0
	while gateway.count_of("HELLO") < n and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return gateway.count_of("HELLO") >= n


func _wait_ready() -> bool:
	var t := 0.0
	while (session.socket == null or session.socket.state != "ready") and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return session.socket != null and session.socket.state == "ready"


func _login_ready() -> void:
	var r: LoginResult = await session.login("gab", "pw", true)
	assert_true(r.ok)
	assert_true(await _wait_ready())


func test_4401_refresh_ok_reconnects() -> void:
	http.set_route("/api/auth/refresh", 200, "{}", JSON_H + ["Set-Cookie: sid=new; Path=/"])
	await _login_ready()
	watch_signals(session)
	cell.drop_all(4401)
	assert_true(await _wait_hello(2))
	assert_true(await _wait_ready())
	assert_signal_not_emitted(session, "signed_out")
	assert_false(session.user.is_empty())
	assert_true(FileAccess.file_exists(jar_path))


func test_4401_refresh_401_signs_out() -> void:
	http.set_route("/api/auth/refresh", 401, "{}", JSON_H)
	await _login_ready()
	watch_signals(session)
	cell.drop_all(4401)
	var t := 0.0
	while get_signal_emit_count(session, "signed_out") == 0 and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_signal_emitted(session, "signed_out")
	assert_true(session.user.is_empty())
	assert_false(FileAccess.file_exists(jar_path))
	assert_true(session.api.jar.is_empty())


func test_4401_refresh_5xx_keeps_jar() -> void:
	http.set_route_seq("/api/auth/refresh", [
		{"status": 503, "body": "down", "headers": []},
		{"status": 200, "body": "{}", "headers": JSON_H},
	])
	await _login_ready()
	watch_signals(session)
	cell.drop_all(4401)
	assert_true(await _wait_hello(2))
	assert_true(await _wait_ready())
	assert_signal_not_emitted(session, "signed_out")
	assert_true(FileAccess.file_exists(jar_path))
	assert_false(session.api.jar.is_empty())
