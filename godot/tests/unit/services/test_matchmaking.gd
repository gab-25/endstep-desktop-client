extends GutTest
## Servizio `Matchmaking`: corpo di `POST /api/queue`, entrata e uscita senza ripetizioni,
## partita trovata (`matched`, `NOTIFICATION queue_matched`, ripiego `lobbiesMine`), annulla che
## si incrocia con la partita, riconciliazione con `GET /api/queue` dopo una riconnessione.
## HTTP e socket finti; mai la coda vera. Le forme di `matched` e `queue_matched` vengono dal
## bundle del sito (U9, non osservate dal vivo).

const MatchmakingScript := preload("res://src/services/matchmaking.gd")
const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/lobby/"
const ME := "00000000-0000-4000-8000-000000000028"
const LOBBY_ID := "00000000-0000-4000-8000-000000000029"
const CREATED_MS := 1798555200000

class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	signal fatal_close(code: int, reason: String)
	signal leaving(client: ApiClient)
	var api: ApiClient
	var socket: EndstepSocket
	var cell_api: CellApi
	var user: Dictionary = {}


class FakeLobby extends Node:
	signal list_updated(list: String)
	var my_tables: Array[TableInfo] = []
	var queue_info: Dictionary = {}
	var interest_calls: Array = [] # [lists, owner]
	var refreshes := 0
	var clock := 10.0
	## Istante di partenza della lettura dei dati attuali, per elenco.
	var started: Dictionary = {}

	func set_interest(lists: Array, owner: String = "screen") -> void:
		interest_calls.append([lists.duplicate(), owner])

	func refresh_all() -> void:
		refreshes += 1

	func now() -> float:
		return clock

	func loaded_after(list: String, t: float) -> bool:
		return float(started.get(list, -1.0)) >= t

	## Come una rilettura di Lobby partita adesso.
	func deliver(list: String) -> void:
		started[list] = clock
		list_updated.emit(list)


var http: FakeHttpServer
var gateway: FakeWsServer
var session: FakeSession
var lobby: FakeLobby
var sock: EndstepSocket
var svc: Node
var now := 1798555300.0
var found_events: Array = []


func before_each() -> void:
	now = 1798555300.0
	found_events = []
	http = FakeHttpServer.new()
	gateway = FakeWsServer.new()
	add_child_autofree(http)
	add_child_autofree(gateway)
	http.start()
	gateway.start()
	gateway.replies["HELLO"] = [JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}})]
	http.set_route("/api/queue", 201, _queue_json(true), JSON_H)
	http.set_route("/api/lobbies/mine", 200, "[]", JSON_H)
	session = FakeSession.new()
	add_child_autofree(session)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	sock = EndstepSocket.new()
	sock.base_url = gateway.origin()
	sock.ws_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}
	sock.backoff = [0.1]
	sock.ping_interval = 60.0
	sock.handshake_timeout = 5.0
	session.add_child(sock)
	session.socket = sock
	session.cell_api = CellApi.new(session.api, sock)
	session.cell_api.trusted_test_origin = http.url()
	lobby = FakeLobby.new()
	add_child_autofree(lobby)
	svc = MatchmakingScript.new()
	svc.session = session
	svc.lobby = lobby
	svc.clock = func() -> float: return now
	add_child_autofree(svc)
	svc.match_found.connect(func(f): found_events.append(f))
	watch_signals(svc)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


## `GET /api/queue` (fixture) con o senza `you`; è anche la risposta di `POST` (oggetto coda).
func _queue_json(with_you: bool, extra: Dictionary = {}) -> String:
	var d: Dictionary = JSON.parse_string(_fix("queue_get"))
	if with_you:
		d["you"] = {"rowId": "00000000-0000-4000-8000-000000000090", "createdAt": CREATED_MS,
			"formats": ["Modern"], "stakes": "ranked", "length": "any",
			"intents": [{"format": "Modern", "stakes": "ranked", "length": "any"}],
			"ratingRange": {}, "ratings": {"Modern": 1500}}
	d.merge(extra, true)
	return JSON.stringify(d)


## Tavolo abbinato in `lobbiesMine` (fixture `lobby_detail` con la scadenza per "Begin").
func _matched_table(deadline_ms: float) -> Dictionary:
	var d: Dictionary = JSON.parse_string(_fix("lobby_detail"))
	d["readyDeadlineAt"] = deadline_ms
	d["status"] = "waiting"
	return d


func _calls() -> Array:
	return http.requests.map(func(r): return "%s %s" % [r["method"], r["path"]])


func _count(method: String, path: String) -> int:
	return _calls().count("%s %s" % [method, path])


func _sign_in() -> void:
	session.user = {"id": ME, "username": "player_a"}
	session.signed_in.emit(session.user)


func _wait_until(cond: Callable, secs: float = 3.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	return cond.call()


func _settle() -> void:
	await wait_process_frames(10)
	await get_tree().create_timer(0.2).timeout


const SELECTION := [{"format_id": "Modern", "deck_id": "deck-m", "ranked": true}]


func _queue_matched(cell := "c2") -> Dictionary:
	return {"kind": "queue_matched", "link": "/lobby/" + LOBBY_ID,
		"cellSocket": {"cell": cell, "host": cell + ".endstep.cc", "ticket": "t"}}


func _start_searching() -> void:
	_sign_in()
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	assert_eq(svc.status, "searching")


func test_queue_body_exact() -> void:
	var sel := [
		{"format_id": "Modern", "deck_id": "deck-m", "ranked": true},
		{"format_id": "Pioneer", "deck_id": "deck-p", "ranked": false},
	]
	assert_eq(MatchmakingScript.queue_body(sel, "ranked", "quick", 200), {
		"formats": ["Modern", "Pioneer"], "stakes": "ranked", "length": "quick",
		"intents": [{"format": "Modern", "stakes": "ranked", "length": "quick"},
			{"format": "Pioneer", "stakes": "casual", "length": "quick"}],
		"ratingRange": {"Modern": 200}, "decks": {"Modern": "deck-m", "Pioneer": "deck-p"}})
	# "Any" (0): nessuna chiave in ratingRange. Formato con valori suoi; deck mancante omesso.
	var sel2 := [
		{"format_id": "Legacy", "deck_id": "", "ranked": true, "stakes": "casual", "length": "long"},
		{"format_id": "Pauper", "deck_id": "deck-x", "ranked": true},
	]
	assert_eq(MatchmakingScript.queue_body(sel2, "either", "standard", 0), {
		"formats": ["Legacy", "Pauper"], "stakes": "either", "length": "standard",
		"intents": [{"format": "Legacy", "stakes": "casual", "length": "long"},
			{"format": "Pauper", "stakes": "either", "length": "standard"}],
		"ratingRange": {}, "decks": {"Pauper": "deck-x"}})
	# Gap: solo ai formati ranked non casual, nei limiti 25–1000.
	var body := MatchmakingScript.queue_body(sel2, "either", "any", 5000)
	assert_eq(body["ratingRange"], {"Pauper": 1000})
	# Senza ladder (nessun formato ranked): tutto "either", niente gap.
	var flat := MatchmakingScript.queue_body([{"format_id": "Pioneer", "deck_id": "deck-p"}],
		"ranked", "any", 100, false)
	assert_eq(flat["stakes"], "either")
	assert_eq(flat["intents"], [{"format": "Pioneer", "stakes": "either", "length": "any"}])
	assert_eq(flat["ratingRange"], {})


func test_join_then_searching() -> void:
	_sign_in()
	var states: Array = []
	svc.status_changed.connect(func(s): states.append(s))
	assert_true(await svc.join(SELECTION, "ranked", "any", 200))
	assert_eq(states, ["joining", "searching"])
	assert_eq(svc.status, "searching")
	assert_almost_eq(svc.searching_since, CREATED_MS / 1000.0, 0.001)
	assert_eq(svc.average_wait, -1)
	assert_eq(_calls(), ["POST /api/queue"])
	var sent: Dictionary = JSON.parse_string(http.requests[0]["body"])
	assert_eq(sent, JSON.parse_string(JSON.stringify(
		MatchmakingScript.queue_body(SELECTION, "ranked", "any", 200))))
	assert_false(http.requests[0]["headers"].has("authorization"), "gateway con il cookie")
	# Già in coda: un secondo join non manda nulla.
	assert_false(await svc.join(SELECTION, "ranked", "any", 200))
	assert_eq(_count("POST", "/api/queue"), 1)


func test_join_failure_no_retry() -> void:
	_sign_in()
	http.set_route("/api/queue", 500, '{"error":"Boom"}', JSON_H)
	assert_false(await svc.join(SELECTION, "ranked", "any", 0))
	await _settle()
	assert_eq(svc.status, "idle")
	assert_string_contains(svc.last_error, "Couldn't join the queue")
	assert_string_contains(svc.last_error, "Boom")
	assert_eq(_calls(), ["POST /api/queue"], "nessuna ripetizione automatica")
	# Cooldown ranked: la coda resta chiusa fino alla scadenza, senza richieste.
	http.set_route("/api/queue", 409,
		'{"code":"ranked_requeue_cooldown","retryAfterSeconds":90,"error":"Cooldown"}', JSON_H)
	assert_false(await svc.join(SELECTION, "ranked", "any", 0))
	assert_almost_eq(svc.cooldown_until, now + 90.0, 0.001)
	assert_string_contains(svc.last_error, "Matchmaking opens again in")
	assert_false(await svc.join(SELECTION, "ranked", "any", 0))
	assert_eq(_count("POST", "/api/queue"), 2)
	# Server occupati (429 server_busy).
	now += 100.0
	http.set_route("/api/queue", 429, '{"code":"server_busy","retryAfterSeconds":12}', JSON_H)
	assert_false(await svc.join(SELECTION, "ranked", "any", 0))
	assert_almost_eq(svc.busy_until, now + 12.0, 0.001)
	assert_string_contains(svc.last_error, "The servers are busy")
	assert_eq(svc.status, "idle")
	assert_eq(_count("POST", "/api/queue"), 3)


func test_join_misdirected_retries_once_on_cell() -> void:
	_sign_in()
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	http.set_route("/api/cells/token", 200, JSON.stringify({"cell": "c2", "origin": http.url(),
		"bearer": "cellbearer2", "expiresAt": now_ms + 600000,
		"sessionExpiresAt": now_ms + 3600000}), JSON_H)
	http.set_route_seq("/api/queue", [
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c2"}', "headers": JSON_H},
		{"status": 201, "body": _queue_json(true), "headers": JSON_H}])
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	assert_eq(_calls(), ["POST /api/queue", "POST /api/cells/token", "POST /api/queue"])
	assert_eq(http.requests[2]["headers"].get("authorization"), "Bearer cellbearer2")
	assert_eq(session.cell_api.cell_for("queue:self"), "c2")
	# Le chiamate seguenti vanno subito alla cell legata.
	assert_true(await svc.cancel())
	assert_eq(_calls()[-1], "DELETE /api/queue")
	assert_eq(http.requests[-1]["headers"].get("authorization"), "Bearer cellbearer2")


func test_cancel_sends_single_delete() -> void:
	await _start_searching()
	http.set_route("/api/queue", 204, "", [])
	assert_true(await svc.cancel())
	assert_eq(svc.status, "idle")
	assert_eq(svc.searching_since, 0.0)
	assert_eq(_count("DELETE", "/api/queue"), 1)
	assert_false(await svc.cancel(), "fuori dalla coda: niente DELETE")
	assert_eq(_count("DELETE", "/api/queue"), 1)
	# Errore: si resta in coda con il messaggio, senza ripetere.
	http.set_route("/api/queue", 201, _queue_json(true), JSON_H)
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	http.set_route("/api/queue", 500, "{}", JSON_H)
	assert_false(await svc.cancel())
	await _settle()
	assert_eq(svc.status, "searching")
	assert_string_contains(svc.last_error, "Couldn't leave the queue")
	assert_eq(_count("DELETE", "/api/queue"), 2)


func test_match_found_emits_and_stops() -> void:
	await _start_searching()
	sock.message.emit("NOTIFICATION", _queue_matched())
	assert_eq(svc.status, "found")
	assert_eq(found_events.size(), 1)
	assert_eq(found_events[0], {"lobby_id": LOBBY_ID, "cell": "c2", "format_id": "Modern",
		"ready_deadline_at": 0, "ranked": false, "source": "notification"})
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY_ID), "c2")
	assert_eq(svc.searching_since, 0.0)
	# Stessa notifica ripetuta, o lo stesso tavolo in lobbiesMine: annunciato una volta sola.
	sock.message.emit("NOTIFICATION", _queue_matched())
	lobby.my_tables = [TableInfo.from_dict(_matched_table(now * 1000.0 + 30000.0))]
	lobby.list_updated.emit("lobbiesMine")
	assert_eq(found_events.size(), 1)
	# Altre notifiche e link non validi: ignorati.
	sock.message.emit("NOTIFICATION", {"kind": "lobby_join", "link": "/lobby/x"})
	sock.message.emit("NOTIFICATION", {"kind": "queue_matched", "link": "/game/abc"})
	assert_eq(found_events.size(), 1)
	await _settle()
	assert_eq(_calls(), ["POST /api/queue"], "nessuna richiesta di coda dopo la partita")


func test_match_found_in_join_response() -> void:
	_sign_in()
	http.set_route("/api/queue", 201, _queue_json(false,
		{"matched": {"lobbyId": LOBBY_ID, "ranked": true, "formatId": "Modern"}}), JSON_H)
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	assert_eq(svc.status, "found")
	assert_eq(found_events, [{"lobby_id": LOBBY_ID, "cell": "", "format_id": "Modern",
		"ready_deadline_at": 0, "ranked": true, "source": "join"}])


func test_match_found_from_lobbies_mine() -> void:
	_sign_in()
	var deadline := now * 1000.0 + 45000.0
	var expired := _matched_table(now * 1000.0 - 1000.0)
	expired["id"] = "old"
	var other := _matched_table(deadline)
	other["seats"] = [{"seat_number": 0, "user_id": "someone", "username": "x"}]
	other["id"] = "not-mine"
	lobby.my_tables = [TableInfo.from_dict(expired), TableInfo.from_dict(other)]
	lobby.list_updated.emit("lobbiesMine")
	assert_eq(found_events.size(), 0, "scaduto o senza il proprio posto: niente")
	lobby.my_tables.append(TableInfo.from_dict(_matched_table(deadline)))
	lobby.list_updated.emit("lobbies")
	assert_eq(found_events.size(), 0, "solo lobbiesMine")
	lobby.list_updated.emit("lobbiesMine")
	assert_eq(found_events.size(), 1)
	assert_eq(found_events[0]["lobby_id"], LOBBY_ID)
	assert_eq(found_events[0]["format_id"], "casual")
	assert_eq(found_events[0]["ready_deadline_at"], int(deadline))
	assert_eq(found_events[0]["source"], "lobbies_mine")


func test_match_found_after_cancel_still_emits() -> void:
	await _start_searching()
	# "Cancel" mentre arriva la partita: il DELETE è in volo, la notifica arriva prima.
	http.held["/api/queue"] = true
	var res := {}
	var run := func(): res["ok"] = await svc.cancel()
	run.call()
	assert_true(await _wait_until(func(): return _count("DELETE", "/api/queue") == 1))
	assert_eq(svc.status, "cancelling")
	sock.message.emit("NOTIFICATION", _queue_matched())
	assert_eq(found_events.size(), 1, "la partita si apre comunque")
	assert_eq(svc.status, "found")
	http.set_route("/api/queue", 204, "", [])
	http.release("/api/queue")
	assert_true(await _wait_until(func(): return res.has("ok")))
	assert_false(res["ok"])
	assert_eq(svc.status, "found", "l'esito del DELETE non riporta a idle")
	assert_eq(_count("DELETE", "/api/queue"), 1)
	# Annulla già concluso, poi la notifica: si annuncia lo stesso.
	sock.message.emit("NOTIFICATION", {"kind": "queue_matched", "link": "/lobby/second",
		"cellSocket": {"cell": "c3", "host": "c3.endstep.cc", "ticket": "t"}})
	assert_eq(found_events.size(), 2)
	http.set_route("/api/queue", 201, _queue_json(true), JSON_H)
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	http.set_route("/api/queue", 204, "", [])
	assert_true(await svc.cancel())
	assert_eq(svc.status, "idle")
	sock.message.emit("NOTIFICATION", {"kind": "queue_matched", "link": "/lobby/third"})
	assert_eq(found_events.size(), 3)
	assert_eq(found_events[2]["lobby_id"], "third")
	assert_eq(svc.status, "found")


func test_match_found_while_join_in_flight() -> void:
	_sign_in()
	http.held["/api/queue"] = true
	var res := {}
	var run := func(): res["ok"] = await svc.join(SELECTION, "ranked", "any", 0)
	run.call()
	assert_true(await _wait_until(func(): return _count("POST", "/api/queue") == 1))
	sock.message.emit("NOTIFICATION", _queue_matched())
	http.release("/api/queue")
	assert_true(await _wait_until(func(): return res.has("ok")))
	assert_true(res["ok"])
	assert_eq(svc.status, "found", "la risposta del POST non riporta a searching")


## I2: dopo una riconnessione Matchmaking non legge nulla da sé: chiede a Lobby di rileggere
## (`refresh_all`, una GET per elenco) e decide quando `queue` e `lobbiesMine` sono arrivati.
func test_reconnect_reconciles_from_lobby_lists() -> void:
	await _start_searching()
	var before := http.requests.size()
	sock.ready_changed.emit(true)
	assert_eq(lobby.refreshes, 1)
	lobby.queue_info = JSON.parse_string(_queue_json(true))
	lobby.deliver("queue")
	assert_eq(svc.status, "searching", "manca ancora lobbiesMine")
	lobby.deliver("lobbiesMine")
	assert_eq(svc.status, "searching", "ancora in coda per il server")
	# Il socket cade di nuovo; intanto il server ci ha tolto dalla coda, senza tavolo.
	lobby.clock += 5.0
	sock.ready_changed.emit(true)
	lobby.queue_info = JSON.parse_string(_queue_json(false))
	lobby.deliver("lobbiesMine")
	lobby.deliver("queue")
	assert_eq(svc.status, "idle")
	assert_eq(svc.last_error, "You are no longer in the queue.")
	assert_eq(found_events.size(), 0)
	await _settle()
	assert_eq(http.requests.size(), before, "nessuna GET propria di Matchmaking")
	assert_eq(_count("POST", "/api/queue"), 1, "nessun rientro automatico")
	# In idle una riconnessione non chiede nulla.
	sock.ready_changed.emit(true)
	assert_eq(lobby.refreshes, 2)


## Dati arrivati da una lettura partita prima della riconnessione: non valgono.
func test_reconnect_ignores_lists_read_before_it() -> void:
	await _start_searching()
	lobby.started = {"queue": lobby.clock, "lobbiesMine": lobby.clock}
	lobby.clock += 1.0
	sock.ready_changed.emit(true)
	lobby.queue_info = JSON.parse_string(_queue_json(false))
	lobby.list_updated.emit("queue")
	lobby.list_updated.emit("lobbiesMine")
	assert_eq(svc.status, "searching", "letture vecchie")
	lobby.deliver("queue")
	lobby.deliver("lobbiesMine")
	assert_eq(svc.status, "idle")


func test_reconnect_finds_matched_table() -> void:
	await _start_searching()
	# Notifica persa mentre il socket era giù: fuori dalla coda, ma con il tavolo abbinato.
	sock.ready_changed.emit(true)
	lobby.queue_info = JSON.parse_string(_queue_json(false))
	lobby.my_tables = [TableInfo.from_dict(_matched_table(now * 1000.0 + 30000.0))] as Array[TableInfo]
	lobby.deliver("queue")
	lobby.deliver("lobbiesMine")
	assert_eq(found_events.size(), 1)
	assert_eq(svc.status, "found")
	assert_eq(svc.last_error, "")
	assert_eq(found_events[0]["source"], "lobbies_mine")
	assert_eq(_calls(), ["POST /api/queue"])


func test_sign_out_resets() -> void:
	await _start_searching()
	session.signed_out.emit()
	assert_eq(svc.status, "idle")
	sock.message.emit("NOTIFICATION", _queue_matched())
	assert_eq(found_events.size(), 0, "fuori dall'account: niente")
	assert_false(await svc.join(SELECTION, "ranked", "any", 0))


## Uscita dall'account durante la ricerca: un DELETE con il client di chi esce, senza attesa.
func test_leaving_while_searching_sends_one_delete() -> void:
	await _start_searching()
	http.set_route("/api/queue", 204, "", [])
	session.leaving.emit(session.api)
	session.signed_out.emit()
	assert_true(await _wait_until(func(): return _count("DELETE", "/api/queue") == 1))
	await _settle()
	assert_eq(_count("DELETE", "/api/queue"), 1)
	# Fuori dalla ricerca non si manda nulla.
	session.leaving.emit(session.api)
	await _settle()
	assert_eq(_count("DELETE", "/api/queue"), 1)


## 4426 durante la ricerca: un DELETE (best effort) e la coda torna idle.
func test_outdated_build_while_searching_leaves_queue() -> void:
	await _start_searching()
	http.set_route("/api/queue", 204, "", [])
	session.fatal_close.emit(4426, "outdated")
	assert_eq(svc.status, "idle")
	assert_true(await _wait_until(func(): return _count("DELETE", "/api/queue") == 1))
	session.fatal_close.emit(4426, "outdated")
	await _settle()
	assert_eq(_count("DELETE", "/api/queue"), 1)


func test_reconnect_finds_table_even_if_still_queued() -> void:
	await _start_searching()
	# Il server tiene la riga in coda (you presente), ma il tavolo abbinato c'è già.
	sock.ready_changed.emit(true)
	lobby.queue_info = JSON.parse_string(_queue_json(true))
	lobby.my_tables = [TableInfo.from_dict(_matched_table(now * 1000.0 + 30000.0))] as Array[TableInfo]
	lobby.deliver("queue")
	lobby.deliver("lobbiesMine")
	assert_eq(found_events.size(), 1)
	assert_eq(svc.status, "found")
	assert_eq(found_events[0]["lobby_id"], LOBBY_ID)
	assert_eq(found_events[0]["source"], "lobbies_mine")


func test_declares_lobbies_mine_interest_while_searching() -> void:
	await _start_searching()
	assert_eq(lobby.interest_calls[-1], [["lobbiesMine", "queue"], "matchmaking"])
	http.held["/api/queue"] = true
	svc.cancel()
	assert_true(await _wait_until(func(): return svc.status == "cancelling"))
	assert_eq(lobby.interest_calls[-1], [["lobbiesMine", "queue"], "matchmaking"], "anche durante l'annulla")
	http.set_route("/api/queue", 204, "", [])
	http.release("/api/queue")
	assert_true(await _wait_until(func(): return svc.status == "idle"))
	assert_eq(lobby.interest_calls[-1], [[], "matchmaking"])
	http.set_route("/api/queue", 201, _queue_json(true), JSON_H)
	assert_true(await svc.join(SELECTION, "ranked", "any", 0))
	sock.message.emit("NOTIFICATION", _queue_matched())
	assert_eq(svc.status, "found")
	assert_eq(lobby.interest_calls[-1], [[], "matchmaking"], "trovata: interesse tolto")
	assert_true(lobby.interest_calls.all(func(c): return c[1] == "matchmaking"))


func test_notification_after_idle_has_no_stale_format() -> void:
	await _start_searching()
	http.set_route("/api/queue", 204, "", [])
	assert_true(await svc.cancel())
	sock.message.emit("NOTIFICATION", _queue_matched())
	assert_eq(found_events.size(), 1)
	assert_eq(found_events[0]["format_id"], "", "nessun formato ereditato dalla coda lasciata")


## `queue_matched` con `cellSocket` valido verso un'altra cell: il socket principale si sposta
## (`ee` di main → `fe` di client-*.js); con la cell del socket nessuna rotta.
func test_queue_matched_moves_socket_to_table_cell() -> void:
	gateway.replies["HELLO"] = [JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}})]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return sock.state == "ready"))
	await _start_searching()
	var c2 := FakeWsServer.new()
	add_child_autofree(c2)
	c2.start()
	c2.replies["HELLO"] = [JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}})]
	var host := "c2." + gateway.host()
	sock.test_cell_hosts[host] = c2.host()
	sock.message.emit("NOTIFICATION", {"kind": "queue_matched", "link": "/lobby/" + LOBBY_ID,
		"cellSocket": {"cell": "c2", "host": host, "ticket": "tkQ"}})
	assert_eq(svc.status, "found")
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY_ID), "c2")
	assert_true(await _wait_until(func(): return sock.state == "ready" and sock.current_cell() == "c2"))
	assert_eq(c2.count_of("HELLO"), 1)


func test_queue_matched_same_cell_no_route() -> void:
	await _start_searching()
	sock.message.emit("NOTIFICATION", _queue_matched("c1"))
	assert_eq(svc.status, "found")
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY_ID), "", "cell del socket: nessuna rotta")
