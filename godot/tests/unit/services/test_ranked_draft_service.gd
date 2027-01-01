extends GutTest
## Autoload `RankedDraft`: hub del draft classificato in background, ritmo, azioni, conferme.

const RankedScript := preload("res://src/services/ranked_draft.gd")
const FIX := "res://tests/fixtures/ranked/"
const JSON_H := ["Content-Type: application/json"]
const HUB := "/api/ranked-draft"
## 2027-01-01T12:00:00Z: prima di `expiresAt` delle fixture.
const NOW := 1798804800000


class FakeSocket extends Node:
	signal message(type: String, payload: Dictionary)
	signal ready_changed(is_ready: bool)


class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	var api: ApiClient
	var socket: Node
	var user: Dictionary = {}


var http: FakeHttpServer
var session: FakeSession
var sock: FakeSocket
var svc: Node
var now := NOW
var hidden := false


func before_each() -> void:
	now = NOW
	hidden = false
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	session = FakeSession.new()
	add_child_autofree(session)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	sock = FakeSocket.new()
	session.add_child(sock)
	session.socket = sock
	svc = RankedScript.new()
	svc.session = session
	svc.clock = func() -> int: return now
	svc.window_hidden = func() -> bool: return hidden
	add_child_autofree(svc)
	watch_signals(svc)


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _serve(name: String) -> void:
	http.set_route(HUB, 200, JSON.stringify(_fx(name)), JSON_H)


func _reqs(path: String, method: String = "") -> Array:
	return http.requests.filter(func(r): return r["path"].split("?")[0] == path and (method == "" or r["method"] == method))


func _settle(frames: int = 30) -> void:
	for i in frames:
		await get_tree().process_frame


func _sign_in(name: String) -> void:
	_serve(name)
	session.user = {"username": "me"}
	session.signed_in.emit(session.user)
	await wait_for_signal(svc.changed, 5)
	await _settle(5)


func _reload(name: String) -> void:
	_serve(name)
	svc.refresh()
	await wait_for_signal(svc.changed, 5)
	await _settle(5)


func test_legge_l_hub_all_accesso() -> void:
	await _sign_in("hub_guest")
	assert_eq(_reqs(HUB).size(), 1)
	assert_true(svc.loaded)
	assert_eq(svc.kind, "offer")
	assert_eq(svc.view, "closed")


func test_ritmo_3_con_pod() -> void:
	await _sign_in("hub_pod_bundle")
	assert_false(svc._poll.is_stopped())
	assert_eq(svc._poll.wait_time, svc.fast_secs)


func test_niente_ritmo_senza_guardare() -> void:
	await _sign_in("hub_recent_bundle")
	assert_true(svc._poll.is_stopped())
	svc.set_watching(true)
	assert_false(svc._poll.is_stopped())
	assert_eq(svc._poll.wait_time, svc.slow_secs)
	svc.set_watching(false)
	assert_true(svc._poll.is_stopped())


func test_finestra_nascosta() -> void:
	hidden = true
	await _sign_in("hub_pod_ready_bundle")
	assert_false(svc._poll.is_stopped())
	assert_eq(svc._poll.wait_time, svc.fast_secs)
	svc.set_watching(true)
	await _reload("hub_run_ready_bundle")
	assert_true(svc._poll.is_stopped())


func test_azione_una_alla_volta() -> void:
	await _sign_in("hub_guest")
	http.set_route(HUB + "/pod-queue", 200, "{}", JSON_H)
	var first: bool = svc.join_pod("p1")
	assert_true(svc.busy)
	var second: bool = svc.join_pod("p1")
	assert_true(first)
	assert_false(second)
	await wait_for_signal(svc.changed, 5)
	await _settle(10)
	assert_false(svc.busy)
	assert_eq(_reqs(HUB + "/pod-queue", "POST").size(), 1)


func test_find_match_applica_la_run() -> void:
	await _sign_in("hub_run_ready_bundle")
	http.set_route(HUB + "/run/queue", 200, JSON.stringify(_fx("run_active_bundle")), JSON_H)
	var before := _reqs(HUB).size()
	assert_true(svc.find_match(200))
	await _settle(40)
	assert_eq(JSON.parse_string(_reqs(HUB + "/run/queue")[0]["body"]), {"ratingRange": 200.0})
	assert_eq(_reqs(HUB).size(), before + 1)
	assert_eq(svc.hub["run"]["status"], "active")


func test_ready_check_una_volta() -> void:
	await _sign_in("hub_pod_ready_bundle")
	await _reload("hub_pod_ready_bundle")
	assert_signal_emit_count(svc, "ready_check", 1)
	assert_eq(get_signal_parameters(svc, "ready_check")[0]["kind"], "pod")


func test_ready_check_scaduto_o_confermato() -> void:
	now = NOW + 120000
	await _sign_in("hub_pod_ready_bundle")
	now = NOW
	var h: Dictionary = _fx("hub_pod_ready_bundle")
	h["readyCheck"]["confirmed"] = true
	http.set_route(HUB, 200, JSON.stringify(h), JSON_H)
	svc.refresh()
	await wait_for_signal(svc.changed, 5)
	assert_signal_not_emitted(svc, "ready_check")


func test_ready_check_finito() -> void:
	await _sign_in("hub_pod_ready_bundle")
	await _reload("hub_pod_bundle")
	assert_signal_emitted(svc, "ready_check_ended")


func test_open_requested_una_volta() -> void:
	await _sign_in("hub_run_drafting_bundle")
	await _reload("hub_run_drafting_bundle")
	await _reload("hub_run_drafting_bundle")
	assert_signal_emit_count(svc, "open_requested", 1)
	assert_eq(get_signal_parameters(svc, "open_requested"), ["draft", "7a6b5c4d-0000-4000-8000-000000000002"])
	assert_true(svc.is_run_draft("7a6b5c4d-0000-4000-8000-000000000002"))
	await _reload("hub_run_playing_bundle")
	assert_eq(get_signal_parameters(svc, "open_requested"), ["match", "m-1111"])
	assert_true(svc.is_run_match("m-1111"))
	assert_eq(svc.live_match_id(), "m-1111")


func test_slot_con_solo_db_id() -> void:
	http.set_route("/api/matches/active", 200, '[{"id":"m-risolto","dbId":4242}]', JSON_H)
	await _sign_in("hub_run_playing_dbid_bundle")
	await _settle(40)
	assert_eq(get_signal_parameters(svc, "open_requested"), ["match", "m-risolto"])
	assert_eq(_reqs("/api/matches/active").size(), 1)
	await _reload("hub_run_playing_dbid_bundle")
	await _settle(20)
	assert_eq(_reqs("/api/matches/active").size(), 1)
	assert_signal_emit_count(svc, "open_requested", 1)


func test_notifica_ranked() -> void:
	await _sign_in("hub_guest")
	var before := _reqs(HUB).size()
	sock.message.emit("NOTIFICATION", {"kind": "ranked_draft_missed", "title": "You missed your pod", "tag": "x"})
	await wait_for_signal(svc.changed, 5)
	assert_signal_emitted_with_parameters(svc, "notice", ["You missed your pod"])
	assert_eq(_reqs(HUB).size(), before + 1)
	sock.message.emit("NOTIFICATION", {"kind": "queue_matched", "title": "Altro"})
	await _settle(10)
	assert_signal_emit_count(svc, "notice", 1)


func test_errore_dell_azione() -> void:
	await _sign_in("hub_guest")
	http.set_route(HUB + "/pod-queue", 409, '{"code":"pod_cooldown","error":"Wait a moment"}', JSON_H)
	assert_true(svc.join_pod("p1"))
	await wait_for_signal(svc.failed, 5)
	assert_eq(svc.last_error, "Wait a moment")
	assert_signal_emitted_with_parameters(svc, "failed", ["Wait a moment"])


func test_rilegge_alla_riconnessione() -> void:
	await _sign_in("hub_guest")
	var before := _reqs(HUB).size()
	sock.ready_changed.emit(true)
	await wait_for_signal(svc.changed, 5)
	assert_eq(_reqs(HUB).size(), before + 1)


func test_logout_ferma_tutto() -> void:
	await _sign_in("hub_run_drafting_bundle")
	assert_signal_emit_count(svc, "open_requested", 1)
	session.user = {}
	session.signed_out.emit()
	assert_eq(svc.hub, {})
	assert_false(svc.loaded)
	assert_true(svc._poll.is_stopped())
	await _sign_in("hub_run_drafting_bundle")
	assert_signal_emit_count(svc, "open_requested", 2)


func test_risoluzione_riprova_dopo_un_vuoto() -> void:
	http.set_route("/api/matches/active", 200, '[]', JSON_H)
	await _sign_in("hub_run_playing_dbid_bundle")
	await _settle(30)
	assert_signal_not_emitted(svc, "open_requested")
	http.set_route("/api/matches/active", 200, '[{"id":"m-risolto","dbId":4242}]', JSON_H)
	await _reload("hub_run_playing_dbid_bundle")
	await _settle(30)
	assert_eq(get_signal_parameters(svc, "open_requested"), ["match", "m-risolto"])
	assert_eq(svc.live_match_id(), "m-risolto")


func test_occupato_fino_alla_rilettura() -> void:
	await _sign_in("hub_guest")
	http.set_route(HUB + "/pod-queue", 200, "{}", JSON_H)
	assert_true(svc.join_pod("p1"))
	var seen_free_before_reload := [false]
	var hub_reads := _reqs(HUB).size()
	svc.changed.connect(func() -> void:
		if not svc.busy and _reqs(HUB).size() == hub_reads:
			seen_free_before_reload[0] = true)
	await _settle(60)
	assert_false(svc.busy)
	assert_gt(_reqs(HUB).size(), hub_reads)
	assert_false(seen_free_before_reload[0], "il pulsante non si riaccende prima della rilettura")


func test_prima_lettura_fallita_riprova() -> void:
	http.set_route(HUB, 500, '{}', JSON_H)
	session.user = {"username": "me"}
	session.signed_in.emit(session.user)
	await wait_for_signal(svc.changed, 5)
	assert_true(svc.read_failed)
	assert_false(svc._poll.is_stopped())
	assert_eq(svc._poll.wait_time, svc.slow_secs)
