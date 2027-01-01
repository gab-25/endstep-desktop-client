extends GutTest
## Autoload `Draft`: sessione del draft in background (stato, scelte, rilettura, eventi).

const DraftScript := preload("res://src/services/draft.gd")
const FIX := "res://tests/fixtures/draft/"
const JSON_H := ["Content-Type: application/json"]
const DRAFT := "bd6622dd-a504-4fe9-ac9f-ae1d769470d7"
const LOBBY := "0fd287af-9de7-4f62-b8a3-4919d20409af"


class FakeSocket extends Node:
	signal message(type: String, payload: Dictionary)
	var cell_origin := ""
	var cell_bearer := "cellsecretAAA111"


class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	var api: ApiClient
	var socket: Node
	var cell_api: CellApi
	var user: Dictionary = {"username": "me"}


var http: FakeHttpServer
var session: FakeSession
var sock: FakeSocket
var svc: Node
var now := 1_000_000


func before_each() -> void:
	now = 1_000_000
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	session = FakeSession.new()
	add_child_autofree(session)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	sock = FakeSocket.new()
	sock.cell_origin = http.url()
	session.add_child(sock)
	session.socket = sock
	session.cell_api = CellApi.new(session.api, sock)
	session.cell_api.trusted_test_origin = http.url()
	svc = DraftScript.new()
	svc.session = session
	svc.clock = func() -> int: return now
	add_child_autofree(svc)
	watch_signals(svc)


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _state(name: String, key: String = "") -> Dictionary:
	var v: Variant = _fx(name)
	return v[key] if key != "" else v


func _reqs(path: String) -> Array:
	return http.requests.filter(func(r): return r["path"].split("?")[0] == path)


func _serve_first() -> void:
	http.set_route("/api/lobbies/%s/draft" % LOBBY, 200, JSON.stringify(_state("draft_state_first")), JSON_H)


func _settle(frames: int = 30) -> void:
	for i in frames:
		await get_tree().process_frame


func test_begin_rilegge() -> void:
	_serve_first()
	svc.begin(LOBBY)
	await wait_for_signal(svc.state_changed, 5)
	assert_eq(_reqs("/api/lobbies/%s/draft" % LOBBY).size(), 1)
	assert_eq(svc.state["pack"].size(), 14)
	assert_eq(svc.draft_id, DRAFT)
	assert_true(svc.is_active())


func test_stato_vecchio_ignorato() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"))
	assert_eq(svc.state["pack"].size(), 13)
	clear_signal_watcher()
	watch_signals(svc)
	sock.message.emit("DRAFT_PACK", _state("draft_state_first"))
	assert_eq(svc.state["pack"].size(), 13, "lo stato più vecchio non torna indietro")
	assert_signal_not_emitted(svc, "state_changed")


func test_pick_una_volta() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	http.set_route("/api/drafts/%s/pick" % DRAFT, 200, JSON.stringify(_state("draft_pick", "response")), JSON_H)
	var second := [null]
	var first_done := [null]
	var run := func() -> void: first_done[0] = await svc.pick("Temporal Conqueror")
	run.call()
	second[0] = await svc.pick("Temporal Conqueror")
	assert_false(second[0], "una seconda scelta durante l'attesa non parte")
	await wait_for_signal(svc.state_changed, 5)
	assert_eq(_reqs("/api/drafts/%s/pick" % DRAFT).size(), 1)
	assert_eq(svc.state["pack"].size(), 13)
	assert_false(svc.picking)


func test_attesa_e_pacchetto_pronto() -> void:
	var waiting := _state("draft_pick", "response")
	waiting["pack"] = []
	svc.begin(LOBBY, waiting)
	clear_signal_watcher()
	watch_signals(svc)
	var next := _state("draft_pick_new_pack", "response") if _fx("draft_pick_new_pack").has("response") else _state("draft_pick_new_pack")
	next["serverNow"] = float(waiting["serverNow"]) + 1000
	next["pack"] = _state("draft_state_first")["pack"]
	sock.message.emit("DRAFT_PACK", next)
	assert_signal_emit_count(svc, "pack_ready", 1)
	sock.message.emit("DRAFT_PACK", next)
	assert_signal_emit_count(svc, "pack_ready", 1, "lo stesso pacchetto non conta due volte")


func test_polling() -> void:
	_serve_first()
	svc.poll_secs = 0.2
	var waiting := _state("draft_pick", "response")
	waiting["pack"] = []
	svc.begin(LOBBY, waiting)
	await wait_seconds(0.7)
	assert_gte(_reqs("/api/lobbies/%s/draft" % LOBBY).size(), 2)


func test_fine_in_background() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"))
	http.set_route("/api/drafts/%s/pick" % DRAFT, 200, JSON.stringify(_state("draft_pick_complete", "response")), JSON_H)
	await svc.pick("X")
	assert_signal_emitted_with_parameters(svc, "completed", [{"source": "draft", "id": DRAFT}])
	assert_eq(svc.pool_ref(), {"source": "draft", "id": DRAFT})
	sock.message.emit("DRAFT_COMPLETE", {"draftId": DRAFT, "lobbyId": LOBBY})
	assert_signal_emit_count(svc, "completed", 1)


func test_sealed_completo() -> void:
	sock.message.emit("DRAFT_COMPLETE", _state("sealed_complete_ws", "payload"))
	var lobby: String = _state("sealed_complete_ws", "payload")["lobbyId"]
	assert_signal_emitted_with_parameters(svc, "completed", [{"source": "sealed", "id": lobby}])


func test_annulla_rifiutato() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"))
	http.set_route("/api/drafts/%s/undo" % DRAFT, 400, '{"error":"pack-already-passed"}', JSON_H)
	var ok: bool = await svc.undo()
	assert_false(ok)
	assert_eq(svc.last_error, tr("Your last pack has been passed on, so that pick is final."))


func test_lato_conservato() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	svc.move_to_side("A", true)
	svc.move_to_side("B", true)
	svc.move_to_side("B", false)
	sock.message.emit("DRAFT_PACK", _state("draft_pick", "response"))
	assert_eq(svc.on_side, ["A"])


func test_kicked_e_chiuso() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	sock.message.emit("DRAFT_KICKED", {"idleSeconds": 90})
	assert_signal_emitted_with_parameters(svc, "ended", [tr("You were removed from this draft")])
	assert_false(svc.is_active())
	svc.begin(LOBBY, _state("draft_state_first"))
	sock.message.emit("LOBBY_CLOSED", {"lobbyId": "altro", "reason": "draft_abandoned"})
	assert_true(svc.is_active(), "un altro tavolo non conta")
	sock.message.emit("LOBBY_CLOSED", {"lobbyId": LOBBY, "reason": "draft_abandoned"})
	assert_signal_emitted_with_parameters(svc, "ended", [tr("This draft was closed")])


func test_posto_rilasciato() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	sock.message.emit("DRAFT_SEAT_RELEASED", {"name": "Ann", "reason": "idle"})
	assert_signal_emitted_with_parameters(svc, "seat_released", [tr("%s was removed for missing picks. A bot picks for their seat now.") % "Ann"])
	sock.message.emit("DRAFT_SEAT_RELEASED", {"name": "Bob", "reason": "left"})
	assert_signal_emitted_with_parameters(svc, "seat_released", [tr("%s left the draft. A bot picks for their seat now.") % "Bob"])


func test_inattivita() -> void:
	var s := _state("draft_state_first")
	s["pickDeadline"] = float(s["serverNow"]) + 25000
	svc.begin(LOBBY, s)
	await _settle(5)
	svc.check_idle()
	svc.check_idle()
	assert_signal_emit_count(svc, "idle_warning", 1)
	assert_signal_emitted_with_parameters(svc, "idle_warning", [25])


func test_uscita() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	http.set_route("/api/drafts/%s/leave" % DRAFT, 200, "{}", JSON_H)
	assert_true(await svc.leave())
	assert_false(svc.is_active())
	assert_eq(svc.state, {})


func test_signed_out() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	session.signed_out.emit()
	assert_false(svc.is_active())
	assert_signal_not_emitted(svc, "ended")


func test_rientro_404() -> void:
	http.set_route("/api/lobbies/L9/draft", 404, '{"error":"not found"}', JSON_H)
	assert_false(await svc.resume_from_lobby("L9"))
	assert_eq(svc.last_error, tr("This draft isn't running"))
	assert_false(svc.is_active())


func test_pacchetto_senza_sessione_avvia() -> void:
	sock.message.emit("DRAFT_PACK", _state("draft_state_first"))
	assert_true(svc.is_active(), "il primo pacchetto apre la sessione (chi non è host)")
	assert_eq(svc.lobby_id, LOBBY)


func test_403_chiude_la_sessione() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	http.set_route("/api/lobbies/%s/draft" % LOBBY, 403, '{"error":"forbidden"}', JSON_H)
	svc.refresh()
	await wait_for_signal(svc.ended, 5)
	assert_signal_emitted_with_parameters(svc, "ended", [tr("You're not in this draft")])
	assert_false(svc.is_active())


func test_404_ripetuti_chiudono() -> void:
	svc.begin(LOBBY, _state("draft_state_first"))
	http.set_route("/api/lobbies/%s/draft" % LOBBY, 404, '{"error":"not found"}', JSON_H)
	for i in 3:
		svc.refresh()
		await wait_until(func() -> bool: return not svc._refreshing, 3.0)
		await wait_process_frames(2)
	assert_signal_emitted_with_parameters(svc, "ended", [tr("This draft isn't running")])
	assert_false(svc.is_active())


func test_deck_in_attesa_per_pool() -> void:
	svc.set_pending_deck({"source": "draft", "id": "D9"}, "deck-1")
	assert_eq(svc.pending_deck({"source": "draft", "id": "D9"}), "deck-1")
	assert_eq(svc.pending_deck({"source": "sealed", "id": "D9"}), "")


func test_fine_del_draft_della_run() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"), true)
	assert_true(svc.ranked_run)
	sock.message.emit("DRAFT_COMPLETE", {"draftId": DRAFT, "lobbyId": LOBBY, "rankedRun": true})
	assert_signal_emitted_with_parameters(svc, "completed", [{"source": "run", "id": DRAFT}])


func test_ranked_run_dal_messaggio() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"))
	assert_false(svc.ranked_run)
	sock.message.emit("DRAFT_COMPLETE", {"draftId": DRAFT, "lobbyId": LOBBY, "rankedRun": true})
	assert_signal_emitted_with_parameters(svc, "completed", [{"source": "run", "id": DRAFT}])


func test_ranked_run_dallo_stato() -> void:
	var s: Dictionary = _state("draft_pick", "response")
	s["rankedRun"] = true
	svc.begin(LOBBY, s)
	assert_true(svc.ranked_run)


func test_nuovo_tavolo_azzera_ranked_run() -> void:
	svc.begin(LOBBY, _state("draft_pick", "response"), true)
	svc.begin("altro-tavolo", {})
	assert_false(svc.ranked_run)
