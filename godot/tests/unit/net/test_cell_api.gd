extends GutTest
## CellApi: le rotte /lobbies vanno alla cell del socket con il suo Bearer; su 421
## CELL_MISDIRECTED si chiede un bearer per l'altra cell (`POST /api/cells/token`, con i cookie)
## e si riprova una volta. ApiErrors: testo dell'errore per la riga di stato.
## Il server HTTP finto fa sia da gateway sia da cell.

const JSON_H := ["Content-Type: application/json"]
## Bearer che Redact non riconosce come token: non deve comparire nei log in nessun caso.
const BEARER := "cellsecretAAA111"
const OTHER_BEARER := "cellsecretBBB222"
const MISDIRECTED := '{"code":"CELL_MISDIRECTED","cell":"c2","origin":"https://c2.example"}'


class FakeSocket:
	extends RefCounted
	var cell_origin := ""
	var cell_bearer := BEARER


var http: FakeHttpServer
var api: ApiClient
var sock: FakeSocket


func before_each() -> void:
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	api = ApiClient.new()
	api.base_url = http.url()
	add_child_autofree(api)
	sock = FakeSocket.new()
	sock.cell_origin = http.url()


func _calls() -> Array:
	var out := []
	for r in http.requests:
		out.append("%s %s" % [r["method"], r["path"]])
	return out


func _auth(i: int) -> Variant:
	return http.requests[i]["headers"].get("authorization")


func _token_route() -> void:
	http.set_route("/api/cells/token", 200,
		JSON.stringify({"origin": http.url(), "bearer": OTHER_BEARER}), JSON_H)


func test_is_ready() -> void:
	assert_true(CellApi.new(api, sock).is_ready())
	sock.cell_bearer = ""
	assert_false(CellApi.new(api, sock).is_ready())
	sock.cell_bearer = BEARER
	sock.cell_origin = ""
	assert_false(CellApi.new(api, sock).is_ready())
	assert_false(CellApi.new(api, null).is_ready())


func test_routes_to_socket_cell_with_bearer() -> void:
	http.set_route("/api/lobbies/L1", 200, '{"id":"L1"}', JSON_H)
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_PATCH, "/lobbies/L1", {"vsBot": true})
	assert_true(r.ok)
	assert_eq(r.data, {"id": "L1"})
	assert_eq(_calls(), ["PATCH /api/lobbies/L1"])
	assert_eq(_auth(0), "Bearer " + BEARER)
	assert_false(http.requests[0]["headers"].has("cookie"), "niente cookie verso la cell")
	assert_eq(JsonUtil.parse(http.requests[0]["body"]), {"vsBot": true})


func test_421_gets_token_and_retries_once() -> void:
	http.set_route_seq("/api/lobbies", [
		{"status": 421, "body": MISDIRECTED, "headers": JSON_H},
		{"status": 201, "body": '{"id":"L9"}', "headers": JSON_H},
	])
	_token_route()
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_POST, "/lobbies", {"name": "x"})
	assert_true(r.ok)
	assert_eq(r.data, {"id": "L9"})
	assert_eq(_calls(), ["POST /api/lobbies", "POST /api/cells/token", "POST /api/lobbies"])
	assert_eq(JsonUtil.parse(http.requests[1]["body"]), {"cell": "c2"})
	assert_false(http.requests[1]["headers"].has("authorization"), "token chiesto con i cookie")
	assert_eq(_auth(2), "Bearer " + OTHER_BEARER)
	assert_eq(JsonUtil.parse(http.requests[2]["body"]), {"name": "x"}, "stesso corpo nel nuovo tentativo")


func test_second_421_is_returned_not_retried() -> void:
	http.set_route("/api/lobbies/L1/launch", 421, MISDIRECTED, JSON_H)
	_token_route()
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_POST, "/lobbies/L1/launch")
	assert_false(r.ok)
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["POST /api/lobbies/L1/launch", "POST /api/cells/token",
		"POST /api/lobbies/L1/launch"], "un solo nuovo tentativo")


func test_token_failure_returns_the_421() -> void:
	http.set_route("/api/lobbies/L1", 421, MISDIRECTED, JSON_H)
	http.set_route("/api/cells/token", 403, '{"error":"Forbidden"}', JSON_H)
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_DELETE, "/lobbies/L1")
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["DELETE /api/lobbies/L1", "POST /api/cells/token"])


func test_other_421_not_retried() -> void:
	http.set_route("/api/lobbies/L1", 421, '{"code":"SOMETHING_ELSE"}', JSON_H)
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["GET /api/lobbies/L1"])


func test_route_key_remembers_cell() -> void:
	http.set_route_seq("/api/lobbies/L9", [
		{"status": 421, "body": MISDIRECTED, "headers": JSON_H},
		{"status": 200, "body": "{}", "headers": JSON_H},
	])
	http.set_route("/api/lobbies/L9/launch", 201, '{"matchId":"M9"}', JSON_H)
	http.set_route("/api/lobbies/L5", 200, "{}", JSON_H)
	_token_route()
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L9", null, "L9")
	assert_true(r.ok)
	r = await cell.request(HTTPClient.METHOD_POST, "/lobbies/L9/launch", null, "L9")
	assert_eq(r.data, {"matchId": "M9"})
	r = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L5", null, "L5")
	assert_true(r.ok)
	assert_eq(_calls(), ["GET /api/lobbies/L9", "POST /api/cells/token", "GET /api/lobbies/L9",
		"POST /api/lobbies/L9/launch", "GET /api/lobbies/L5"])
	assert_eq(_auth(3), "Bearer " + OTHER_BEARER, "stessa chiave: subito alla cell giusta")
	assert_eq(_auth(4), "Bearer " + BEARER, "un'altra chiave resta sulla cell del socket")


func _log_text() -> String:
	return FileAccess.get_file_as_string("%s/endstep-%s.log" % [Log.DIR, Time.get_date_string_from_system()])


func test_bearer_not_in_logs() -> void:
	var old := Log.debug_enabled
	Log.debug_enabled = true
	http.set_route_seq("/api/lobbies/by-code/ABCD1234/join", [
		{"status": 421, "body": MISDIRECTED, "headers": JSON_H},
		{"status": 500, "body": '{"error":"boom"}', "headers": JSON_H},
	])
	_token_route()
	var cell := CellApi.new(api, sock)
	var r: ApiResult = await cell.request(HTTPClient.METHOD_POST, "/lobbies/by-code/ABCD1234/join")
	Log.debug_enabled = old
	assert_eq(r.status, 500)
	var text := _log_text()
	assert_true(text.contains("CELL_MISDIRECTED"), "il 421 si registra")
	for s in [BEARER, OTHER_BEARER, "ABCD1234"]:
		assert_false(text.contains(s), s)


func test_describe_lists_issues() -> void:
	var r := ApiResult.new()
	r.status = 400
	r.error = "http"
	r.data = {"error": "Deck is not legal", "deckOwnerIsYou": true, "issues": [
		{"cardName": "Lightning Bolt", "message": "is banned"}, {"message": "Deck has fewer than 60 cards"},
		{"cardName": "x"}, "junk"]}
	assert_eq(ApiErrors.describe("Couldn't start the game", r),
		"Couldn't start the game: Deck is not legal (Lightning Bolt is banned; Deck has fewer than 60 cards)")


func test_describe_message_code_and_network() -> void:
	var r := ApiResult.new()
	r.status = 422
	r.error = "http"
	r.data = {"code": "unsupported_site", "message": "Auto-import isn't available for this link."}
	assert_eq(ApiErrors.describe("Couldn't import", r), "Couldn't import: Auto-import isn't available for this link.")
	r.data = {"code": "BUSY"}
	r.status = 503
	assert_eq(ApiErrors.describe("Couldn't create the table", r), "Couldn't create the table (error 503: BUSY).")
	r.data = "plain"
	assert_eq(ApiErrors.describe("X", r), "X (error 503).")
	r.error = "network"
	r.status = 0
	assert_eq(ApiErrors.describe("X", r), "X: can't reach Endstep.")
