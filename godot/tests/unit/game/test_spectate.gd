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
	func emit_env(type: String, payload: Dictionary, match_id := "m1") -> void:
		envelope_received.emit({"type": type, "payload": payload, "matchId": match_id})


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
	r.data = {"state": _state_with_prompt(), "viewers": []}
	api.reply = r
	svc = MatchService.new()
	svc.api = api
	add_child_autofree(svc)
	svc.configure(main)


func test_spectate_cannot_act() -> void:
	var live := []
	svc.connection_changed.connect(func(s: String): live.append(s))
	svc.spectate("m1")
	await wait_frames(2)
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
	await wait_frames(2)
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
	await wait_frames(2)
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
	await wait_frames(2)
	assert_eq(s2.status, "ended")
	assert_eq(s2.end_reason, "Partita non trovata o già finita")


func test_leave_on_exit() -> void:
	svc.spectate("m1")
	await wait_frames(2)
	remove_child(svc)
	assert_eq(api.calls.back(), [HTTPClient.METHOD_POST, "/api/matches/m1/spectate/leave"])
	svc.free()


func _delta(base_seq: int, extra := {}) -> Dictionary:
	var d := {"baseSeq": base_seq, "hashV": 2, "patch": {"state": {"turnNumber": 5,
			"sequenceNumber": base_seq + 1}, "players": [{"i": 0, "life": 7}]}}
	d.merge(extra, true)
	return d


func _pings() -> Array:
	return main.sent.filter(func(m: Dictionary) -> bool: return m["type"] == "PING")


func test_delta_applies_and_wrong_base_pings_once() -> void:
	svc.spectate("m1")
	await wait_frames(2)
	var seq: int = svc.state.sequence_number
	main.emit_env("GAME_DELTA", _delta(seq))
	assert_eq(svc.state.sequence_number, seq + 1)
	assert_eq(svc.state.turn_number, 5)
	assert_eq(svc.state.players[0].life, 7)
	assert_null(svc.prompt)
	assert_eq(_pings().size(), 0)
	# base sbagliata: un PING con seq e causa
	main.emit_env("GAME_DELTA", _delta(seq + 50))
	assert_eq(_pings().size(), 1)
	assert_eq(_pings()[0]["payload"], {"matchId": "m1", "seq": seq + 1, "cause": "base"})
	# secondo delta fuori base subito dopo: nessun nuovo PING
	main.emit_env("GAME_DELTA", _delta(seq + 60))
	assert_eq(_pings().size(), 1)
	# hashV sconosciuto: stesso limite
	main.emit_env("GAME_DELTA", _delta(seq + 1, {"hashV": 99}))
	assert_eq(_pings().size(), 1)
	assert_eq(svc.state.sequence_number, seq + 1)
