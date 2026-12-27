extends GutTest

var server: FakeHttpServer
var client: ApiClient


func before_each() -> void:
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	client = ApiClient.new()
	add_child_autofree(client)
	client.base_url = "http://127.0.0.1:%d" % server.port
	client.user_agent = "EndstepDesktop/9.9"


func test_sends_user_agent_and_cookies() -> void:
	client.jar.store_from_headers(client.base_url + "/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	server.set_route("/api/me", 200, '{"id": 7}', ["Content-Type: application/json"])
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, "/api/me")
	assert_true(r.ok)
	assert_eq(r.data["id"], 7)
	assert_eq(typeof(r.data["id"]), TYPE_INT)
	var req: Dictionary = server.requests[0]
	assert_eq(req["headers"]["user-agent"], "EndstepDesktop/9.9")
	assert_eq(req["headers"]["cookie"], "sid=abc")


func test_stores_set_cookie_from_response() -> void:
	server.set_route("/api/auth/login", 200, "{}", ["Content-Type: application/json", "Set-Cookie: sid=xyz; Path=/"])
	server.set_route("/api/me", 200, "{}", ["Content-Type: application/json"])
	await client.request(HTTPClient.METHOD_POST, "/api/auth/login", {"u": "a"})
	await client.request(HTTPClient.METHOD_GET, "/api/me")
	assert_eq(server.requests[0]["body"], '{"u":"a"}')
	assert_eq(server.requests[1]["headers"]["cookie"], "sid=xyz")


func test_bearer_request_omits_cookies() -> void:
	client.jar.store_from_headers(client.base_url + "/", PackedStringArray(["Set-Cookie: sid=abc; Path=/"]))
	server.set_route("/cell", 200, "{}", ["Content-Type: application/json"])
	await client.request(HTTPClient.METHOD_GET, server.url("/cell"), null, "ecb1.tok")
	var h: Dictionary = server.requests[0]["headers"]
	assert_eq(h["authorization"], "Bearer ecb1.tok")
	assert_false(h.has("cookie"))


func test_bad_json_returns_error_not_crash() -> void:
	server.set_route("/api/x", 200, '{"a":', ["Content-Type: application/json"])
	watch_signals(client)
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, "/api/x")
	assert_false(r.ok)
	assert_eq(r.error, "bad_json")
	assert_signal_emitted(client, "protocol_error")


func test_network_error() -> void:
	var closed := TCPServer.new()
	closed.listen(0, "127.0.0.1")
	var p := closed.get_local_port()
	closed.stop()
	client.base_url = "http://127.0.0.1:%d" % p
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, "/api/x")
	assert_false(r.ok)
	assert_eq(r.error, "network")


func test_empty_json_body_is_not_error() -> void:
	server.set_route("/api/x", 204, "", ["Content-Type: application/json"])
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, "/api/x")
	assert_true(r.ok)
	assert_null(r.data)
	assert_eq(r.error, "")
