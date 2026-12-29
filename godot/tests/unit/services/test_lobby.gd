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
	var api: ApiClient
	var socket: EndstepSocket
	var user: Dictionary = {}


var http: FakeHttpServer
var gateway: FakeWsServer
var session: FakeSession
var sock: EndstepSocket
var svc: Node
var now := 1000.0


func before_each() -> void:
	now = 1000.0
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


func _wait_until(cond: Callable, secs: float = 3.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	return cond.call()


func _settle() -> void:
	await wait_process_frames(10)
	await get_tree().create_timer(0.15).timeout


func _sign_in() -> void:
	session.user = {"id": "1", "username": "guest"}
	session.signed_in.emit(session.user)


func _changed(lists: Array) -> void:
	sock.message.emit("LISTS_CHANGED", {"lists": lists})


func test_interest_sent_on_ready_and_after_reconnect() -> void:
	_sign_in()
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return gateway.count_of("LISTS_INTEREST") == 1))
	var sent: Array = gateway.received.filter(func(r): return r["type"] == "LISTS_INTEREST")
	assert_eq(sent[0]["payload"]["lists"], LobbyScript.LISTS)
	# Prima apertura: tutti gli elenchi si leggono una volta.
	for p in ["/api/lobbies", "/api/lobbies/mine", "/api/matches/live", "/api/matches/active",
			"/api/drafts/active", "/api/queue"]:
		assert_true(await _wait_until(func(): return _count(p) == 1), p)
	assert_true(await _wait_until(func(): return svc.tables.size() == 1))
	assert_eq(svc.my_tables.size(), 1)
	assert_eq(svc.live_matches.size(), 3)
	assert_eq(svc.my_matches.size(), 1)
	# Il socket cade e si riconnette: interesse rimandato, elenchi riletti (nessun RESUMED).
	gateway.drop_all()
	assert_true(await _wait_until(func(): return gateway.count_of("LISTS_INTEREST") == 2))
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2))
	assert_eq(gateway.connection_count, 2)


func test_lists_changed_refetches_only_named() -> void:
	_sign_in()
	await _settle()
	var before := http.requests.size() # solo /api/live/figures
	_changed(["lobbiesMine"])
	now += 0.5
	await _settle()
	assert_eq(http.requests.size(), before, "il sito aspetta 700 ms prima di rileggere")
	now += 0.3
	assert_true(await _wait_until(func(): return _count("/api/lobbies/mine") == 1))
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
	_sign_in()
	await _settle()
	http.held["/api/lobbies"] = true
	_changed(["lobbies"])
	now += 1.0
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 1))
	_changed(["lobbies"])
	_changed(["lobbies", "spectatable"])
	_changed(["lobbies"])
	now += 1.0
	await _settle()
	assert_eq(_count("/api/lobbies"), 1, "al massimo una richiesta in volo per elenco")
	http.release("/api/lobbies")
	assert_true(await _wait_until(func(): return svc.tables.size() == 1))
	await _settle()
	assert_eq(_count("/api/lobbies"), 1, "non prima di 5 s dalla rilettura precedente")
	now += 4.5 # 5,5 s dall'inizio della prima rilettura (partita a +1 s)
	assert_true(await _wait_until(func(): return _count("/api/lobbies") == 2))
	now += 30.0
	await _settle()
	assert_eq(_count("/api/lobbies"), 2, "tre cambi durante il caricamento = una sola rilettura")


func test_spectatable_waits_fifteen_seconds() -> void:
	_sign_in()
	await _settle()
	_changed(["spectatable"])
	now += 1.0
	assert_true(await _wait_until(func(): return _count("/api/matches/live") == 1))
	_changed(["spectatable"])
	now += 10.0
	await _settle()
	assert_eq(_count("/api/matches/live"), 1)
	now += 5.0
	assert_true(await _wait_until(func(): return _count("/api/matches/live") == 2))


func test_figures_interval_respected() -> void:
	_sign_in()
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


func test_stops_on_signed_out() -> void:
	_sign_in()
	sock.connect_gateway(CookieJar.new())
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
	sock.connect_gateway(CookieJar.new())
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


func test_refresh_all_loads_every_list_once() -> void:
	_sign_in()
	await _settle()
	svc.refresh_all()
	svc.refresh_all()
	assert_true(await _wait_until(func(): return _count("/api/queue") == 1))
	await _settle()
	for p in ["/api/lobbies", "/api/lobbies/mine", "/api/matches/live", "/api/matches/active",
			"/api/drafts/active", "/api/queue"]:
		assert_eq(_count(p), 1, p)
	assert_eq(svc.queue_entries.size(), JsonUtil.parse(_fix("queue_get"))["rows"].size())
