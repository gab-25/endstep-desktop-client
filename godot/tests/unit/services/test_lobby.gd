extends GutTest
## Servizio `Lobby`: interesse sugli elenchi, riletture su LISTS_CHANGED (ritardo, limite per
## elenco, accorpamento), contatore online, uscita. Socket principale finto (FakeWsServer) e
## HTTP finto; orologio iniettato.

const LobbyScript := preload("res://src/services/lobby.gd")
const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/lobby/"

## Session finta: gli stessi segnali e campi che `Lobby` legge dall'autoload.
class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	signal fatal_close(code: int, reason: String)
	var api: ApiClient
	var socket: EndstepSocket
	var cell_api: CellApi = null
	var user: Dictionary = {}


var http: FakeHttpServer
var gateway: FakeWsServer
var session: FakeSession
var sock: EndstepSocket
var svc: Node
var now := 1000.0
var minimized := false


func before_each() -> void:
	now = 1000.0
	minimized = false
	http = FakeHttpServer.new()
	gateway = FakeWsServer.new()
	add_child_autofree(http)
	add_child_autofree(gateway)
	http.start()
	gateway.start()
	gateway.replies["HELLO"] = [JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}})]
	_routes()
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
	svc = LobbyScript.new()
	svc.session = session
	svc.clock = func() -> float: return now
	svc.jitter = 0.0
	svc.hidden = func() -> bool: return minimized
	add_child_autofree(svc)
	watch_signals(svc)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


func _routes() -> void:
	http.set_route("/api/lobbies", 200, _fix("lobbies_get"), JSON_H)
	http.set_route("/api/lobbies/mine", 200, "[" + _fix("lobby_detail") + "]", JSON_H)
	http.set_route("/api/matches/live", 200, _fix("matches_live"), JSON_H)
	http.set_route("/api/matches/active", 200, _fix("matches_active"), JSON_H)
	http.set_route("/api/drafts/active", 200, "[]", JSON_H)
	http.set_route("/api/queue", 200, _fix("queue_get"), JSON_H)
	http.set_route("/api/live/figures", 200, _fix("live_figures"), JSON_H)


func _count(path: String) -> int:
	return http.requests.filter(func(r): return r["path"] == path).size()


func _list_requests() -> int:
	return http.requests.filter(func(r): return r["path"] != "/api/live/figures").size()


func _interests() -> Array:
	return gateway.received.filter(func(r): return r["type"] == "LISTS_INTEREST")


func _wait_until(cond: Callable, secs: float = 3.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	return cond.call()


func _settle() -> void:
	await wait_process_frames(10)
	await get_tree().create_timer(0.15).timeout


## Accesso con l'interesse dato (le schermate chiamano `set_interest`).
func _sign_in(lists: Array = LobbyScript.LISTS) -> void:
	session.user = {"id": "1", "username": "guest"}
	session.signed_in.emit(session.user)
	svc.set_interest(lists)


func _connect_ready() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return sock.state == "ready"))
	await _settle()


func _changed(lists: Array) -> void:
	sock.message.emit("LISTS_CHANGED", {"lists": lists})


const ALL_PATHS := ["/api/lobbies", "/api/lobbies/mine", "/api/matches/live", "/api/matches/active",
	"/api/drafts/active", "/api/queue"]


func test_interest_sent_on_ready_and_after_reconnect() -> void:
	_sign_in()
	# All'ingresso nell'interesse: ogni elenco (mai letto) si legge una volta.
	for p in ALL_PATHS:
		assert_true(await _wait_until(func(): return _count(p) == 1), p)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return _interests().size() == 1))
	assert_eq(_interests()[0]["payload"]["lists"], LobbyScript.LISTS)
	assert_true(await _wait_until(func(): return svc.tables.size() == 1))
	assert_eq(svc.my_tables.size(), 1)
	assert_eq(svc.live_matches.size(), 3)
	assert_eq(svc.my_matches.size(), 1)
	await _settle()
	for p in ALL_PATHS:
		assert_eq(_count(p), 1, "la prima apertura del socket non rilegge: " + p)
	# Il socket cade e si riconnette: interesse rimandato, elenchi riletti (nessun RESUMED).
	gateway.drop_all()
	assert_true(await _wait_until(func(): return _interests().size() == 2))
	assert_eq(_interests()[1]["payload"]["lists"], LobbyScript.LISTS)
	for p in ALL_PATHS:
		assert_true(await _wait_until(func(): return _count(p) == 2), p)
	assert_eq(gateway.connection_count, 2)


func test_no_requests_without_interest() -> void:
	_sign_in([])
	await _connect_ready()
	assert_eq(_interests().size(), 1)
	assert_eq(_interests()[0]["payload"]["lists"], [], "insieme iniziale vuoto")
	_changed(LobbyScript.LISTS)
	now += 30.0
	await _settle()
	svc.refresh_all()
	await _settle()
	assert_eq(_list_requests(), 0, "senza interesse nessun elenco si legge")
	assert_eq(_count("/api/live/figures"), 1, "le cifre restano: barra superiore")


func test_interest_message_has_only_declared_set() -> void:
	_sign_in([])
	await _connect_ready()
	svc.set_interest(["queue", "lobbies", "nonsense"])
	assert_true(await _wait_until(func(): return _interests().size() == 2))
	assert_eq(_interests()[1]["payload"]["lists"], ["lobbies", "queue"])
	svc.set_interest(["lobbies", "queue"])
	await _settle()
	assert_eq(_interests().size(), 2, "stesso insieme: nessun invio")
	assert_eq(_count("/api/lobbies"), 1)
	assert_eq(_count("/api/queue"), 1)
	assert_eq(_list_requests(), 2, "solo gli elenchi dichiarati")
	svc.set_interest(["lobbies"])
	assert_true(await _wait_until(func(): return _interests().size() == 3))
	assert_eq(_interests()[2]["payload"]["lists"], ["lobbies"])
	gateway.drop_all()
	assert_true(await _wait_until(func(): return _interests().size() == 4))
	assert_eq(_interests()[3]["payload"]["lists"], ["lobbies"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2))
	await _settle()
	assert_eq(_count("/api/queue"), 1, "fuori interesse: non riletto alla riconnessione")


func test_entering_interest_respects_stale_time_and_dirty() -> void:
	_sign_in(["lobbies", "queue"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 1 and _count("/api/queue") == 1))
	await _settle()
	# Fuori e dentro entro la staleTime (3 s; 30 s per la coda): nessuna rilettura.
	svc.set_interest([])
	now += 2.0
	svc.set_interest(["lobbies", "queue"])
	await _settle()
	assert_eq(_count("/api/lobbies"), 1)
	assert_eq(_count("/api/queue"), 1)
	# Oltre la staleTime di lobbies ma non della coda.
	svc.set_interest([])
	now += 20.0
	svc.set_interest(["lobbies", "queue"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2))
	await _settle()
	assert_eq(_count("/api/queue"), 1, "coda: staleTime 30 s")
	# Sporco: LISTS_CHANGED mentre era fuori, riletto all'ingresso anche se recente.
	svc.set_interest([])
	_changed(["queue", "lobbies"])
	now += 1.0
	await _settle()
	assert_eq(_count("/api/queue"), 1, "fuori interesse: nessuna rilettura")
	svc.set_interest(["queue"])
	assert_true(await _wait_until(func(): return _count("/api/queue") == 2))
	await _settle()
	assert_eq(_count("/api/lobbies"), 2)
	# Una rilettura in attesa quando l'elenco esce resta da fare al rientro.
	_changed(["queue"])
	svc.set_interest([])
	now += 10.0
	await _settle()
	assert_eq(_count("/api/queue"), 2)
	svc.set_interest(["queue"])
	assert_true(await _wait_until(func(): return _count("/api/queue") == 3))


func test_lists_changed_refetches_only_named() -> void:
	_sign_in()
	await _settle()
	now += 10.0
	var before := http.requests.size()
	_changed(["lobbiesMine"])
	now += 0.5
	await _settle()
	assert_eq(http.requests.size(), before, "il sito aspetta 700 ms prima di rileggere")
	now += 0.3
	assert_true(await _wait_until(func(): return _count("/api/lobbies/mine") == 2))
	await _settle()
	assert_eq(http.requests.size(), before + 1, "solo l'elenco nominato")
	assert_eq(svc.my_tables.size(), 1)
	assert_eq(svc.my_tables[0].id, TableInfo.from_dict(JsonUtil.parse(_fix("lobby_detail"))).id)
	assert_signal_emitted_with_parameters(svc, "list_updated", ["lobbiesMine"])
	# Elenchi non nostri (liveState) e sconosciuti: nessuna richiesta.
	_changed(["liveState", "nonsense"])
	now += 2.0
	await _settle()
	assert_eq(http.requests.size(), before + 1)


func test_lists_changed_coalesces_while_in_flight() -> void:
	_sign_in(["lobbies"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 1))
	await _settle()
	now += 10.0
	http.held["/api/lobbies"] = true
	_changed(["lobbies"])
	now += 1.0
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2))
	_changed(["lobbies"])
	_changed(["lobbies", "spectatable"])
	_changed(["lobbies"])
	now += 1.0
	await _settle()
	assert_eq(_count("/api/lobbies"), 2, "al massimo una richiesta in volo per elenco")
	http.release("/api/lobbies")
	await _settle()
	assert_eq(_count("/api/lobbies"), 2, "non prima di 5 s dalla rilettura precedente")
	now += 4.5 # 5,5 s dall'inizio della rilettura (partita a +1 s)
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 3))
	now += 30.0
	await _settle()
	assert_eq(_count("/api/lobbies"), 3, "tre cambi durante il caricamento = una sola rilettura")
	assert_eq(_count("/api/matches/live"), 0, "spectatable fuori interesse")


func test_spectatable_waits_fifteen_seconds() -> void:
	_sign_in(["spectatable"])
	assert_true(await _wait_until(func(): return _count("/api/matches/live") == 1))
	_changed(["spectatable"])
	now += 10.0
	await _settle()
	assert_eq(_count("/api/matches/live"), 1)
	now += 5.0
	assert_true(await _wait_until(func(): return _count("/api/matches/live") == 2))


func test_figures_interval_respected() -> void:
	_sign_in([])
	assert_true(await _wait_until(func(): return _count("/api/live/figures") == 1))
	assert_true(await _wait_until(func(): return svc.online == 2415))
	assert_eq(svc.matches_in_progress, 553)
	assert_signal_emitted(svc, "figures_changed")
	now += LobbyScript.FIGURES_INTERVAL - 1.0
	await _settle()
	assert_eq(_count("/api/live/figures"), 1, "mai prima dei 150 s del sito")
	now += 1.0
	assert_true(await _wait_until(func(): return _count("/api/live/figures") == 2))
	await _settle()
	assert_eq(_count("/api/live/figures"), 2)


func test_figures_need_session() -> void:
	now += 1000.0
	await _settle()
	assert_eq(http.requests.size(), 0, "senza sessione nessuna richiesta")


func test_paused_while_minimized() -> void:
	_sign_in(["lobbies"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 1 and _count("/api/live/figures") == 1))
	minimized = true
	now += 10.0
	_changed(["lobbies"])
	now += 10.0
	await _settle()
	assert_eq(_count("/api/lobbies"), 1, "minimizzato: nessuna rilettura")
	minimized = false
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2), "al ripristino")
	# Cifre: la scadenza da minimizzato salta un intervallo senza richiesta.
	minimized = true
	now = 1000.0 + LobbyScript.FIGURES_INTERVAL
	await _settle()
	minimized = false
	await _settle()
	assert_eq(_count("/api/live/figures"), 1, "nessuna richiesta né al ripristino")
	now += LobbyScript.FIGURES_INTERVAL - 1.0
	await _settle()
	assert_eq(_count("/api/live/figures"), 1)
	now += 1.0
	assert_true(await _wait_until(func(): return _count("/api/live/figures") == 2))


func test_fatal_close_stops_figures() -> void:
	_sign_in(["lobbies"])
	assert_true(await _wait_until(func(): return _count("/api/live/figures") == 1))
	session.fatal_close.emit(4426, "build")
	_changed(["lobbies"])
	now += LobbyScript.FIGURES_INTERVAL * 3
	await _settle()
	assert_eq(_count("/api/live/figures"), 1)
	assert_eq(_count("/api/lobbies"), 1)


func test_stops_on_signed_out() -> void:
	_sign_in()
	await _connect_ready()
	assert_true(await _wait_until(func(): return svc.tables.size() == 1 and svc.online == 2415))
	http.held["/api/live/figures"] = true
	http.held["/api/lobbies"] = true
	now += LobbyScript.FIGURES_INTERVAL
	_changed(["lobbies"])
	now += 6.0
	assert_true(await _wait_until(func(): return _count("/api/live/figures") == 2 and _count("/api/lobbies") == 2))
	session.user = {}
	session.signed_out.emit()
	assert_eq(svc.tables.size(), 0)
	assert_eq(svc.my_tables.size(), 0)
	assert_eq(svc.live_matches.size(), 0)
	assert_eq(svc.online, 0)
	assert_eq(svc.interest(), [], "l'interesse si svuota all'uscita")
	# Risposte arrivate dopo l'uscita: scartate.
	http.release("/api/live/figures")
	http.release("/api/lobbies")
	await _settle()
	await _settle()
	assert_eq(svc.online, 0)
	assert_eq(svc.tables.size(), 0)
	var n := http.requests.size()
	_changed(["lobbies"])
	now += LobbyScript.FIGURES_INTERVAL * 3
	await _settle()
	assert_eq(http.requests.size(), n, "niente cifre né elenchi dopo l'uscita")


func test_parse_failure_keeps_previous_list() -> void:
	_sign_in()
	assert_true(await _wait_until(func(): return svc.tables.size() == 1 and svc.live_matches.size() == 3))
	var log_path := "user://logs/endstep-%s.log" % Time.get_date_string_from_system()
	var log_before := FileAccess.get_file_as_string(log_path).length()
	http.set_route("/api/lobbies", 200, "{\"unexpected\":true}", JSON_H)
	http.set_route("/api/matches/live", 500, "{\"error\":\"boom\"}", JSON_H)
	_changed(["lobbies", "spectatable"])
	now += 20.0
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2 and _count("/api/matches/live") == 2))
	await _settle()
	assert_eq(svc.tables.size(), 1, "una risposta malformata non svuota l'elenco")
	assert_eq(svc.live_matches.size(), 3, "un errore non svuota l'elenco")
	var tail := FileAccess.get_file_as_string(log_path).substr(log_before)
	assert_string_contains(tail, "lobby: elenco lobbies non valido")
	assert_string_contains(tail, "lobby: elenco spectatable non valido")


func test_refresh_all_loads_every_interest_list_once() -> void:
	_sign_in()
	assert_true(await _wait_until(func(): return _count("/api/queue") == 1))
	await _settle()
	now += 10.0
	svc.refresh_all()
	svc.refresh_all()
	assert_true(await _wait_until(func(): return _count("/api/queue") == 2))
	await _settle()
	for p in ALL_PATHS:
		assert_eq(_count(p), 2, p)
	assert_eq(svc.queue_entries.size(), JsonUtil.parse(_fix("queue_get"))["rows"].size())


func test_interest_is_union_of_owners() -> void:
	_sign_in([])
	await _connect_ready()
	svc.set_interest(["lobbies", "queue"])
	assert_true(await _wait_until(func(): return _interests().size() == 2))
	svc.set_interest(["lobbiesMine"], "matchmaking")
	assert_true(await _wait_until(func(): return _interests().size() == 3))
	assert_eq(_interests()[2]["payload"]["lists"], ["lobbies", "lobbiesMine", "queue"])
	assert_true(await _wait_until(func(): return _count("/api/lobbies/mine") == 1),
		"l'elenco che entra con un altro proprietario si legge")
	assert_eq(svc.interest(), ["lobbies", "lobbiesMine", "queue"])
	# Lo stesso elenco da due proprietari: chi si svuota non lo toglie all'altro.
	svc.set_interest(["lobbies", "lobbiesMine"])
	assert_true(await _wait_until(func(): return _interests().size() == 4))
	assert_eq(_interests()[3]["payload"]["lists"], ["lobbies", "lobbiesMine"])
	svc.set_interest([], "matchmaking")
	await _settle()
	assert_eq(_interests().size(), 4, "unione invariata: nessun invio")
	assert_eq(svc.interest(), ["lobbies", "lobbiesMine"])
	# La schermata esce: resta solo ciò che dichiara Matchmaking.
	svc.set_interest(["lobbiesMine"], "matchmaking")
	svc.set_interest([])
	assert_true(await _wait_until(func(): return _interests().size() == 5))
	assert_eq(_interests()[4]["payload"]["lists"], ["lobbiesMine"])
	# LISTS_CHANGED rilegge un elenco tenuto solo dall'altro proprietario.
	var before := _count("/api/lobbies/mine")
	now += 10.0
	_changed(["lobbiesMine", "lobbies"])
	now += 1.1
	assert_true(await _wait_until(func(): return _count("/api/lobbies/mine") == before + 1))
	await _settle()
	assert_eq(_count("/api/lobbies"), 1, "lobbies è fuori dall'unione")
	# L'uscita dall'account svuota tutti i proprietari.
	session.signed_out.emit()
	assert_eq(svc.interest(), [])


## Gioca legge `formatOptions`, `lengthOptions` e `you` dalla stessa `GET /api/queue` dell'elenco.
func test_queue_info_keeps_whole_response() -> void:
	assert_eq(svc.queue_info, {})
	_sign_in(["queue"])
	assert_true(await _wait_until(func(): return not svc.queue_info.is_empty()))
	var fix: Dictionary = JsonUtil.parse(_fix("queue_get"))
	assert_eq(svc.queue_info["formatOptions"], fix["formatOptions"])
	assert_eq(svc.queue_info["lengthOptions"], fix["lengthOptions"])
	assert_true(svc.queue_info.has("you"))
	session.user = {}
	session.signed_out.emit()
	assert_eq(svc.queue_info, {}, "svuotata all'uscita")


func _queue_with_you() -> String:
	var d: Dictionary = JsonUtil.parse(_fix("queue_get"))
	d["you"] = {"rowId": "r-me", "createdAt": 1798555200000, "formats": ["Modern"],
		"stakes": "ranked", "length": "any"}
	return JSON.stringify(d)


func _bind_queue_cell() -> void:
	session.cell_api = CellApi.new(session.api, sock)
	session.cell_api.trusted_test_origin = http.url()
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	http.set_route("/api/cells/token", 200, JSON.stringify({"cell": "c2", "origin": http.url(),
		"bearer": "cellbearer2", "expiresAt": now_ms + 600000,
		"sessionExpiresAt": now_ms + 3600000}), JSON_H)
	session.cell_api.bind("queue:self", "c2")


## I2: l'elenco `queue` si legge con l'instradamento della coda (cell legata dopo un 421), come
## POST e DELETE di Matchmaking; gli altri elenchi restano sul gateway con il cookie.
func test_queue_list_uses_bound_queue_cell() -> void:
	_bind_queue_cell()
	_sign_in(["queue", "lobbies"])
	assert_true(await _wait_until(func(): return _count("/api/queue") == 1 and _count("/api/lobbies") == 1))
	var q: Array = http.requests.filter(func(r): return r["path"] == "/api/queue")
	assert_eq(q[0]["headers"].get("authorization"), "Bearer cellbearer2")
	var l: Array = http.requests.filter(func(r): return r["path"] == "/api/lobbies")
	assert_false(l[0]["headers"].has("authorization"))


## I2: in ricerca, alla riconnessione con Gioca aperta si leggono i 4 elenchi una volta sola
## (come il sito), non 6: Matchmaking non fa letture proprie e decide da `list_updated`.
func test_reconnect_while_searching_reads_each_list_once() -> void:
	http.set_route("/api/queue", 200, _queue_with_you(), JSON_H)
	_sign_in(["lobbies", "lobbiesMine", "activeMatches", "queue"])
	await _connect_ready()
	await _settle()
	var mm: Node = load("res://src/services/matchmaking.gd").new()
	mm.session = session
	mm.lobby = svc
	mm.clock = func() -> float: return 1798555300.0
	add_child_autofree(mm)
	assert_true(await mm.join([{"format_id": "Modern", "deck_id": "d", "ranked": true}], "ranked", "any", 0))
	assert_eq(mm.status, "searching")
	await _settle()
	var before := http.requests.size()
	now += 10.0
	gateway.drop_all()
	assert_true(await _wait_until(func(): return sock.state != "ready"))
	assert_true(await _wait_until(func(): return sock.state == "ready"))
	assert_true(await _wait_until(func(): return http.requests.size() >= before + 4))
	await _settle()
	await get_tree().create_timer(0.3).timeout
	var after: Array = http.requests.slice(before).map(func(r): return "%s %s" % [r["method"], r["path"]])
	after.sort()
	assert_eq(after, ["GET /api/lobbies", "GET /api/lobbies/mine", "GET /api/matches/active", "GET /api/queue"])
	assert_eq(mm.status, "searching", "ancora in coda per il server")
	# Il server ci ha tolti dalla coda: alla prossima riconnessione si torna a idle.
	http.set_route("/api/queue", 200, _fix("queue_get"), JSON_H)
	now += 10.0
	gateway.drop_all()
	assert_true(await _wait_until(func(): return mm.status == "idle"))
	assert_eq(mm.last_error, "You are no longer in the queue.")
