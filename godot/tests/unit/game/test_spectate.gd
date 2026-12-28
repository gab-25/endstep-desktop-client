extends GutTest
## MatchService.spectate: nessuna azione, nessuna richiesta, aggiornamenti dal socket principale.

class StubMain extends RefCounted:
	signal message(type: String, payload: Dictionary)
	signal envelope_received(msg: Dictionary)
	signal ready_changed(ready: bool)
	var cell_origin := ""
	var sent: Array = []
	func send(type: String, payload: Dictionary) -> bool:
		sent.append({"type": type, "payload": payload})
		return true
	func emit_env(type: String, payload: Dictionary, match_id := "m1", seq := -1) -> void:
		var m := {"type": type, "payload": payload, "matchId": match_id}
		if seq >= 0:
			m["seq"] = seq
		envelope_received.emit(m)


class FakeApi:
	extends ApiClient
	var calls: Array = []
	var reply: ApiResult = null
	func request(method: int, path: String, _body: Variant = null, _bearer: String = "") -> ApiResult:
		calls.append([method, path])
		return reply


var main: StubMain
var api: FakeApi
var svc: MatchService


func _state_with_prompt() -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/game_state_initial.json"))
	return d


func before_each() -> void:
	main = StubMain.new()
	api = FakeApi.new()
	add_child_autofree(api)
	var r := ApiResult.new()
	r.ok = true
	r.status = 200
	# Forma osservata dal vivo (Task 18): stateSeq accanto a state, non dentro.
	r.data = {"state": _state_with_prompt(), "stateSeq": 1000, "viewers": []}
	api.reply = r
	svc = MatchService.new()
	svc.api = api
	add_child_autofree(svc)
	svc.configure(main)
	svc.resync_jitter_ms = 0


func test_spectate_cannot_act() -> void:
	var live := []
	svc.connection_changed.connect(func(s: String): live.append(s))
	svc.spectate("m1")
	await wait_physics_frames(2)
	assert_eq(api.calls[0], [HTTPClient.METHOD_POST, "/api/matches/m1/spectate"])
	assert_true(svc.spectating)
	assert_not_null(svc.state)
	assert_eq(svc.status, "live")
	assert_false(svc.can_act)
	assert_null(svc.prompt)
	assert_eq(svc.local_seat, -1)
	assert_false(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_false(svc.concede_game())
	assert_false(svc.concede_match())
	svc.set_phase_stops([], [])
	assert_eq(main.sent.size(), 0, "nessun messaggio inviato dallo spettatore")
	assert_has(live, "live")


func test_spectate_follows_main_socket_and_prompt_stays_hidden() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	var s2 := _state_with_prompt()
	s2["sequenceNumber"] = Card.to_int(s2.get("sequenceNumber")) + 5
	s2["pendingAction"] = {"type": "PRIORITY", "promptVersion": 3, "message": "x"}
	var states := []
	svc.state_changed.connect(func(s: GameState): states.append(s))
	var prompts := []
	svc.prompt_changed.connect(func(p): prompts.append(p))
	main.emit_env("GAME_STATE", s2)
	assert_eq(states.size(), 1)
	assert_null(svc.prompt)
	assert_false(svc.can_act)
	assert_eq(prompts.size(), 0)
	var events := []
	svc.event_received.connect(func(e: Dictionary): events.append(e))
	main.emit_env("GAME_EVENT", {"type": "SPELL_CAST", "sequenceNumber": 99})
	assert_eq(events.size(), 1)
	main.emit_env("GAME_EVENT", {"type": "X"}, "altra")
	assert_eq(events.size(), 1, "altre partite scartate")


func test_spectate_ended_and_errors() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	main.emit_env("SPECTATE_ENDED", {"matchId": "m1"})
	assert_eq(svc.status, "ended")
	assert_ne(svc.end_reason, "")
	var r := ApiResult.new()
	r.ok = false
	r.status = 404
	api.reply = r
	var s2 := MatchService.new()
	s2.api = api
	add_child_autofree(s2)
	s2.configure(StubMain.new())
	s2.spectate("zz")
	await wait_physics_frames(2)
	assert_eq(s2.status, "ended")
	assert_eq(s2.end_reason, "Partita non trovata o già finita")


func test_leave_on_exit() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	remove_child(svc)
	assert_eq(api.calls.back(), [HTTPClient.METHOD_POST, "/api/matches/m1/spectate/leave"])
	svc.free()


func _delta(base_seq: int, extra := {}) -> Dictionary:
	var d := {"baseSeq": base_seq, "hashV": 2, "patch": {"state": {"turnNumber": 5,
			"sequenceNumber": 42}, "players": [{"i": 0, "life": 7}]}}
	d.merge(extra, true)
	return d


func _pings() -> Array:
	return main.sent.filter(func(m: Dictionary) -> bool: return m["type"] == "PING")


## seq e baseSeq stanno sull'involucro e sono diversi da sequenceNumber.
func test_delta_uses_envelope_seq_and_state_seq_after_post() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	assert_eq(svc._last_seq, 1000, "stateSeq della risposta POST")
	main.emit_env("GAME_DELTA", _delta(1000), "m1", 1500)
	assert_eq(svc.state.sequence_number, 42)
	assert_eq(svc.state.turn_number, 5)
	assert_eq(svc.state.players[0].life, 7)
	assert_eq(svc._last_seq, 1500)
	assert_null(svc.prompt)
	assert_eq(_pings().size(), 0)
	# successivo in catena
	main.emit_env("GAME_DELTA", _delta(1500), "m1", 1600)
	assert_eq(svc._last_seq, 1600)
	assert_eq(_pings().size(), 0)


func test_old_or_duplicate_frames_ignored_without_ping() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	main.emit_env("GAME_DELTA", _delta(1000), "m1", 1500)
	var states := []
	svc.state_changed.connect(func(s: GameState): states.append(s))
	main.emit_env("GAME_DELTA", _delta(1000), "m1", 1500)
	main.emit_env("GAME_DELTA", _delta(7), "m1", 1200)
	main.emit_env("GAME_STATE", _state_with_prompt(), "m1", 1400)
	assert_eq(states.size(), 0)
	assert_eq(svc._last_seq, 1500)
	assert_eq(_pings().size(), 0)


func test_wrong_base_pings_once_with_envelope_seq_and_full_state_resets_limit() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	main.emit_env("GAME_DELTA", _delta(1000), "m1", 1500)
	main.emit_env("GAME_DELTA", _delta(777), "m1", 1600)
	assert_eq(_pings().size(), 1)
	assert_eq(_pings()[0]["payload"], {"matchId": "m1", "seq": 1500, "cause": "base"})
	main.emit_env("GAME_DELTA", _delta(778), "m1", 1700)
	assert_eq(_pings().size(), 1, "limite di frequenza")
	main.emit_env("GAME_DELTA", _delta(1500, {"hashV": 99}), "m1", 1800)
	assert_eq(_pings().size(), 1)
	assert_eq(svc._last_seq, 1500)
	# uno stato completo azzera il limite
	main.emit_env("GAME_STATE", _state_with_prompt(), "m1", 2000)
	assert_eq(svc._last_seq, 2000)
	main.emit_env("GAME_DELTA", _delta(5), "m1", 2100)
	assert_eq(_pings().size(), 2)
	assert_eq(_pings()[1]["payload"]["seq"], 2000)


func test_delta_without_state_asks_resync() -> void:
	svc.spectating = true
	svc.match_id = "m1"
	svc._main_only = true
	main.emit_env("GAME_DELTA", _delta(1), "m1", 10)
	assert_eq(_pings().size(), 1)
	assert_eq(_pings()[0]["payload"]["cause"], "delta_gap")


func test_frame_without_seq_does_not_poison_last_seq() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	assert_eq(svc._last_seq, 1000)
	# stato senza seq nell'involucro: applicato, _last_seq invariato (mai sequenceNumber)
	main.emit_env("GAME_STATE", _state_with_prompt())
	assert_eq(svc._last_seq, 1000)
	# frame con seq piccoli: applicati
	main.emit_env("GAME_DELTA", _delta(1000), "m1", 1001)
	assert_eq(svc._last_seq, 1001)
	assert_eq(svc.state.players[0].life, 7)
	main.emit_env("GAME_DELTA", _delta(1001), "m1", 1002)
	assert_eq(svc._last_seq, 1002)
	assert_eq(_pings().size(), 0)


func test_switch_to_main_only_resets_seq() -> void:
	svc.spectate("m1")
	await wait_physics_frames(2)
	svc._last_seq = 1798382338805017
	svc._enter_main_only()
	assert_eq(svc._last_seq, -1)
	var n := []
	svc.state_changed.connect(func(_s: GameState): n.append(1))
	main.emit_env("GAME_STATE", _state_with_prompt(), "m1", 50)
	assert_eq(n.size(), 1)
	assert_eq(svc._last_seq, 50)
	main.emit_env("GAME_DELTA", _delta(50), "m1", 51)
	assert_eq(svc._last_seq, 51)
	assert_eq(svc.state.players[0].life, 7)
