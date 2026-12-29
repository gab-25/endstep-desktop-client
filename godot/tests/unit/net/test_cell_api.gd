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


## Risposta di /api/cells/token come la manda il server (scadenza in ms).
func _token_body(cell := "c2", bearer := OTHER_BEARER, origin := "", exp_in_ms := 600000) -> String:
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	return JSON.stringify({"cell": cell, "origin": origin if origin != "" else http.url(),
		"bearer": bearer, "expiresAt": now + exp_in_ms, "sessionExpiresAt": now + 3600000})


func _token_route() -> void:
	http.set_route("/api/cells/token", 200, _token_body(), JSON_H)


func _cell() -> CellApi:
	var c := CellApi.new(api, sock)
	c.trusted_test_origin = http.url()
	return c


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
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_PATCH, "/lobbies/L1", {"vsBot": true})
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
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_POST, "/lobbies", {"name": "x"})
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
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_POST, "/lobbies/L1/launch")
	assert_false(r.ok)
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["POST /api/lobbies/L1/launch", "POST /api/cells/token",
		"POST /api/lobbies/L1/launch"], "un solo nuovo tentativo")


func test_token_failure_returns_the_421() -> void:
	http.set_route("/api/lobbies/L1", 421, MISDIRECTED, JSON_H)
	http.set_route("/api/cells/token", 403, '{"error":"Forbidden"}', JSON_H)
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_DELETE, "/lobbies/L1")
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["DELETE /api/lobbies/L1", "POST /api/cells/token"])


func test_other_421_not_retried() -> void:
	http.set_route("/api/lobbies/L1", 421, '{"code":"SOMETHING_ELSE"}', JSON_H)
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_eq(r.status, 421)
	assert_eq(_calls(), ["GET /api/lobbies/L1"])


func test_route_key_from_path() -> void:
	assert_eq(CellApi.route_key_for("/lobbies/L9"), "lobby:L9")
	assert_eq(CellApi.route_key_for("/lobbies/L9/seats/me/deck"), "lobby:L9")
	assert_eq(CellApi.route_key_for("/lobbies/L9?x=1"), "lobby:L9")
	assert_eq(CellApi.route_key_for("/matches/M1/backlog"), "match:M1")
	assert_eq(CellApi.route_key_for("/drafts/D1"), "draft:D1")
	assert_eq(CellApi.route_key_for("/tournaments/T1/x"), "tournament:T1")
	assert_eq(CellApi.route_key_for("/queue"), "queue:self")
	assert_eq(CellApi.route_key_for("/queue/activity"), "queue:self")
	assert_eq(CellApi.route_key_for("/lobbies"), "")
	assert_eq(CellApi.route_key_for("/lobbies/"), "")
	assert_eq(CellApi.route_key_for("/decks/D1"), "")


func test_route_key_remembers_cell() -> void:
	http.set_route_seq("/api/lobbies/L9", [
		{"status": 421, "body": MISDIRECTED, "headers": JSON_H},
		{"status": 200, "body": "{}", "headers": JSON_H},
	])
	http.set_route("/api/lobbies/L9/launch", 201, '{"matchId":"M9"}', JSON_H)
	http.set_route("/api/lobbies/L5", 200, "{}", JSON_H)
	_token_route()
	var cell := _cell()
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L9")
	assert_true(r.ok)
	assert_eq(cell.cell_for("lobby:L9"), "c2")
	r = await cell.request(HTTPClient.METHOD_POST, "/lobbies/L9/launch")
	assert_eq(r.data, {"matchId": "M9"})
	r = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L5")
	assert_true(r.ok)
	assert_eq(_calls(), ["GET /api/lobbies/L9", "POST /api/cells/token", "GET /api/lobbies/L9",
		"POST /api/lobbies/L9/launch", "GET /api/lobbies/L5"])
	assert_eq(_auth(3), "Bearer " + OTHER_BEARER, "stesso tavolo: subito alla cell giusta")
	assert_eq(_auth(4), "Bearer " + BEARER, "un altro tavolo resta sulla cell del socket")


func test_explicit_route_key() -> void:
	http.set_route("/api/lobbies/by-code/ABCD1234/join", 200, '{"id":"L4"}', JSON_H)
	_token_route()
	var cell := _cell()
	cell.bind("lobby:L4", "c2")
	var r: ApiResult = await cell.request(HTTPClient.METHOD_POST, "/lobbies/by-code/ABCD1234/join", null,
		"lobby:L4")
	assert_true(r.ok)
	assert_eq(_calls(), ["POST /api/cells/token", "POST /api/lobbies/by-code/ABCD1234/join"])
	assert_eq(_auth(1), "Bearer " + OTHER_BEARER)


## Dopo un create reindirizzato l'id del tavolo nuovo è legato alla cell che l'ha creato.
func test_created_lobby_bound_to_its_cell() -> void:
	http.set_route_seq("/api/lobbies", [
		{"status": 421, "body": MISDIRECTED, "headers": JSON_H},
		{"status": 201, "body": '{"id":"L9"}', "headers": JSON_H},
	])
	http.set_route("/api/lobbies/L9", 200, "{}", JSON_H)
	_token_route()
	var cell := _cell()
	await cell.request(HTTPClient.METHOD_POST, "/lobbies", {"name": "x"})
	assert_eq(cell.cell_for("lobby:L9"), "c2")
	var r: ApiResult = await cell.request(HTTPClient.METHOD_PATCH, "/lobbies/L9", {"vsBot": true})
	assert_true(r.ok)
	assert_eq(_calls(), ["POST /api/lobbies", "POST /api/cells/token", "POST /api/lobbies",
		"PATCH /api/lobbies/L9"], "diretto, senza un secondo 421 né un nuovo token")
	assert_eq(_auth(3), "Bearer " + OTHER_BEARER)


## bind da `cellSocket.cell`: la prima chiamata va già alla cell giusta.
func test_bind() -> void:
	http.set_route("/api/lobbies/L1", 200, "{}", JSON_H)
	_token_route()
	var cell := _cell()
	cell.bind("lobby:L1", "c2")
	cell.bind("lobby:L2", "not-a-cell")
	assert_eq(cell.cell_for("lobby:L2"), "", "cell non valida ignorata")
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_true(r.ok)
	assert_eq(_calls(), ["POST /api/cells/token", "GET /api/lobbies/L1"])
	assert_eq(_auth(1), "Bearer " + OTHER_BEARER)


func test_expired_token_is_requested_again() -> void:
	http.set_route("/api/lobbies/L1", 200, "{}", JSON_H)
	_token_route() # scade fra 10 minuti: si tiene al massimo 5 minuti
	var cell := _cell()
	var clock := [int(Time.get_unix_time_from_system() * 1000.0)]
	cell.now_ms = func() -> int: return clock[0]
	cell.bind("lobby:L1", "c2")
	await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	clock[0] += 300000 - 6000 # mancano 6 s al limite di 5 minuti: ancora buono
	await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	clock[0] += 2000 # mancano 4 s: se ne chiede uno nuovo
	await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_eq(_calls(), ["POST /api/cells/token", "GET /api/lobbies/L1", "GET /api/lobbies/L1",
		"POST /api/cells/token", "GET /api/lobbies/L1"])


func test_401_drops_credentials_without_retry() -> void:
	http.set_route_seq("/api/lobbies/L1", [
		{"status": 401, "body": '{"error":"Unauthorized"}', "headers": JSON_H},
		{"status": 200, "body": "{}", "headers": JSON_H},
	])
	_token_route()
	var cell := _cell()
	cell.bind("lobby:L1", "c2")
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_eq(r.status, 401)
	assert_eq(_calls(), ["POST /api/cells/token", "GET /api/lobbies/L1"], "nessun nuovo tentativo")
	r = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_true(r.ok)
	assert_eq(_calls()[2], "POST /api/cells/token", "bearer dimenticato: se ne chiede uno nuovo")


func test_invalid_token_is_discarded() -> void:
	http.set_route("/api/lobbies/L1", 421, MISDIRECTED, JSON_H)
	var bad := [
		_token_body("c3"),
		_token_body("c2", OTHER_BEARER, "https://evil.example"),
		_token_body("c2", ""),
		_token_body("c2", "bad bearer!"),
		_token_body("c2", OTHER_BEARER, "", -1000),
		'{"cell":"c2","origin":"%s","bearer":"%s"}' % [http.url(), OTHER_BEARER],
	]
	for body in bad:
		http.requests.clear()
		http.set_route("/api/cells/token", 200, body, JSON_H)
		var r: ApiResult = await _cell().request(HTTPClient.METHOD_GET, "/lobbies/L1")
		assert_eq(r.status, 421, body)
		assert_eq(_calls(), ["GET /api/lobbies/L1", "POST /api/cells/token"], body)


func test_valid_origin() -> void:
	assert_true(CellApi.valid_origin("c2", "https://c2.endstep.cc", "endstep.cc"))
	for o in ["http://c2.endstep.cc", "https://c2.endstep.cc:8443", "https://u:p@c2.endstep.cc",
			"https://c2.endstep.cc/", "https://c3.endstep.cc", "https://c2.evil.cc", "https://c2.endstep.cc.evil"]:
		assert_false(CellApi.valid_origin("c2", o, "endstep.cc"), o)
	assert_false(CellApi.valid_origin("x2", "https://x2.endstep.cc", "endstep.cc"))
	# Senza origine di prova si confronta con l'host del gateway (base_url di ApiClient).
	api.base_url = "https://endstep.cc"
	var cell := CellApi.new(api, sock)
	assert_false(cell._accept_token("c2", JsonUtil.parse(_token_body())).size() > 0, "http su 127.0.0.1")
	var ok: Dictionary = cell._accept_token("c2", JsonUtil.parse(_token_body("c2", OTHER_BEARER,
		"https://c2.endstep.cc")))
	assert_eq(ok.get("bearer"), OTHER_BEARER)


## Chiave già legata a c2: un 421 verso c3 chiede il token di c3 una volta sola e lega la chiave a c3.
func test_second_421_on_bound_key_gets_new_token_once() -> void:
	http.set_route_seq("/api/lobbies/L1", [
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c3"}', "headers": JSON_H},
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c3"}', "headers": JSON_H},
		{"status": 200, "body": "{}", "headers": JSON_H},
	])
	http.set_route_seq("/api/cells/token", [
		{"status": 200, "body": _token_body("c2"), "headers": JSON_H},
		{"status": 200, "body": _token_body("c3", "bearerC3"), "headers": JSON_H},
	])
	var cell := _cell()
	cell.bind("lobby:L1", "c2")
	var r: ApiResult = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_eq(r.status, 421, "il secondo 421 si restituisce")
	assert_eq(_calls(), ["POST /api/cells/token", "GET /api/lobbies/L1", "POST /api/cells/token",
		"GET /api/lobbies/L1"])
	assert_eq(JsonUtil.parse(http.requests[2]["body"]), {"cell": "c3"})
	assert_eq(_auth(3), "Bearer bearerC3")
	assert_eq(cell.cell_for("lobby:L1"), "c3")
	r = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	assert_true(r.ok)
	assert_eq(_calls().size(), 5, "token di c3 ancora valido: nessuna nuova richiesta")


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
	var r: ApiResult = await _cell().request(HTTPClient.METHOD_POST, "/lobbies/by-code/ABCD1234/join")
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


## Un token chiesto prima di `reset` (uscita o nuovo accesso) e arrivato dopo non si tiene: nessuna
## credenziale né rotta vecchia (generazione `k` del sito).
func test_token_in_flight_after_reset_is_discarded() -> void:
	var cell := _cell()
	cell.bind("lobby:L1", "c2")
	_token_route()
	http.held["/api/cells/token"] = true
	http.set_route("/api/lobbies/L1", 200, '{"id":"L1"}', JSON_H)
	var res := {}
	var go := func() -> void:
		res["r"] = await cell.request(HTTPClient.METHOD_GET, "/lobbies/L1")
	go.call()
	var t := 0.0
	while _calls().size() < 1 and t < 3.0:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	assert_eq(_calls(), ["POST /api/cells/token"])
	cell.reset(sock)
	http.release("/api/cells/token")
	t = 0.0
	while not res.has("r") and t < 3.0:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	assert_true(res.has("r"))
	assert_eq((res["r"] as ApiResult).error, "cell_auth", "token della sessione vecchia scartato")
	assert_eq(_calls(), ["POST /api/cells/token"], "nessuna chiamata con il token vecchio")
	assert_eq(cell._creds, {}, "nessuna credenziale scritta")
	assert_eq(cell.cell_for("lobby:L1"), "")


## `POST /lobbies` rifiutato dalla cell con 421 verso c1: una ripetizione sul gateway con il cookie
## (`ke` del sito), senza token.
func test_create_misdirected_to_c1_falls_back_to_gateway() -> void:
	http.set_route_seq("/api/lobbies", [
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c1"}', "headers": JSON_H},
		{"status": 201, "body": '{"id":"L5"}', "headers": JSON_H},
	])
	var cell := _cell()
	var r: ApiResult = await cell.request(HTTPClient.METHOD_POST, "/lobbies", {"name": "x"})
	assert_true(r.ok)
	assert_eq(r.data, {"id": "L5"})
	assert_eq(_calls(), ["POST /api/lobbies", "POST /api/lobbies"])
	assert_eq(_auth(0), "Bearer " + BEARER)
	assert_eq(_auth(1), null, "gateway con il cookie, senza bearer")
	assert_eq(JsonUtil.parse(http.requests[1]["body"]), {"name": "x"})
	# Una rotta che non è la creazione non ricade sul gateway: token per c1 e ripetizione lì.
	http.set_route("/api/lobbies/L5", 421, '{"code":"CELL_MISDIRECTED","cell":"c1"}', JSON_H)
	http.set_route("/api/cells/token", 403, "{}", JSON_H)
	r = await cell.request(HTTPClient.METHOD_PATCH, "/lobbies/L5", {"name": "y"})
	assert_eq(r.status, 421)
	assert_eq(_calls().slice(2), ["PATCH /api/lobbies/L5", "POST /api/cells/token"])
