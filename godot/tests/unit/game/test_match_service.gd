extends GutTest

class StubMain extends RefCounted:
	signal message(type: String, payload: Dictionary)
	signal envelope_received(msg: Dictionary)
	signal ready_changed(ready: bool)
	var cell_origin := ""
	var sent: Array = []
	var ticket_replies: Array = [] # una per GAME_ATTACH; vuota = nessuna risposta
	var open := true

	func send(type: String, payload: Dictionary) -> bool:
		if not open:
			return false
		sent.append({"type": type, "payload": payload})
		if type == "GAME_ATTACH" and not ticket_replies.is_empty():
			var r: Dictionary = ticket_replies.pop_front()
			r["matchId"] = payload["matchId"]
			envelope_received.emit.call_deferred({"type": "GAME_ATTACH_TICKET", "payload": r})
		return true

	## Come il server: il matchId sta nell'involucro, non nel payload.
	func emit_env(type: String, payload: Dictionary, match_id := "m1", seq := -1) -> void:
		var m := {"type": type, "payload": payload}
		if match_id != "":
			m["matchId"] = match_id
		if seq >= 0:
			m["seq"] = seq
		envelope_received.emit(m)

	func count_of(type: String) -> int:
		var n := 0
		for s in sent:
			if s["type"] == type:
				n += 1
		return n

class PlainMain extends RefCounted:
	signal message(type: String, payload: Dictionary)
	var cell_origin := ""
	var open := false
	var ticket := {}
	var sent: Array = []

	func send(type: String, payload: Dictionary) -> bool:
		if not open:
			return false
		sent.append(type)
		if type == "GAME_ATTACH":
			var r := ticket.duplicate()
			r["matchId"] = payload["matchId"]
			message.emit.call_deferred("GAME_ATTACH_TICKET", r)
		return true

var server: FakeWsServer
var main: StubMain
var svc: MatchService


func before_each() -> void:
	server = FakeWsServer.new()
	add_child_autofree(server)
	server.start()
	main = StubMain.new()
	main.cell_origin = server.origin()
	svc = MatchService.new()
	add_child_autofree(svc)
	svc.configure(main, func() -> GameSocket:
		var g := GameSocket.new()
		g.user_agent = "EndstepDesktop/9.9"
		return g)
	svc.retry_delay = 0.05
	svc.ticket_timeout = 0.0


func _fixture() -> String:
	return FileAccess.get_file_as_string("res://tests/fixtures/game_state_initial.json")


func _ticket() -> Dictionary:
	return {"path": "/play/x/ws", "ticket": "tkt", "expiresAt": 1}


func _go_live(acts := true) -> void:
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"matchId":"m1","audience":"0","engine":"forge","acts":%s}}' % str(acts).to_lower(),
		'{"type":"GAME_STATE","seq":1798382338805017,"payload":%s}' % _fixture(),
	]
	main.ticket_replies = [_ticket()]
	svc.attach("m1")
	assert_true(await _wait_for(func(): return svc.state != null))


func _wait_for(cond: Callable, secs: float = 5.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return cond.call()


func test_attach_flow_emits_state_and_prompt() -> void:
	watch_signals(svc)
	await _go_live()
	assert_eq(main.sent[0]["type"], "GAME_ATTACH")
	assert_eq(main.sent[0]["payload"]["matchId"], "m1")
	assert_eq(server.received[0]["type"], "ATTACH")
	assert_eq(server.received[0]["payload"]["ticket"], "tkt")
	assert_signal_emitted(svc, "state_changed")
	assert_signal_emitted(svc, "prompt_changed")
	assert_eq(svc.prompt.type, "YES_NO")
	assert_eq(svc.local_seat, 0)
	assert_true(svc.can_act)
	assert_eq(svc.status, "live")
	assert_false(svc.is_replay)


func test_main_socket_game_stream_is_ignored() -> void:
	await _go_live()
	watch_signals(svc)
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()))
	main.emit_env("GAME_EVENT", {"type": "X"})
	assert_signal_not_emitted(svc, "state_changed")
	assert_signal_not_emitted(svc, "event_received")


func test_send_action_wraps_prompt_version() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") > 0))
	var p: Dictionary = server.received[server.received.size() - 1]["payload"]
	assert_eq(p["type"], "PASS_PRIORITY")
	assert_eq(p["matchId"], "m1")
	assert_eq(int(p["promptVersion"]), svc.prompt.prompt_version)
	assert_true(p.has("actionId"))
	assert_false(svc.can_act)


func test_send_action_goes_to_main_when_not_acts() -> void:
	await _go_live(false)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_eq(main.count_of("GAME_ACTION"), 1)
	assert_eq(server.count_of("GAME_ACTION"), 0)


func test_exempt_actions_have_no_prompt_version() -> void:
	await _go_live()
	svc.set_phase_stops(["UPKEEP"], ["END"])
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") > 0))
	var p: Dictionary = server.received[server.received.size() - 1]["payload"]
	assert_eq(p["type"], "SET_PHASE_STOPS")
	assert_eq(p["phaseStopsMyTurn"], ["UPKEEP"])
	assert_eq(p["phaseStopsOppTurn"], ["END"])
	assert_eq(p["autoPassUntil"], {"mode": "none"})
	assert_false(p.has("promptVersion"))
	assert_true(svc.can_act) # le azioni esenti non toccano can_act


func test_action_error_reenables_prompt() -> void:
	await _go_live()
	watch_signals(svc)
	svc.send_action({"type": "PASS_PRIORITY"})
	assert_false(svc.can_act)
	server.send_all('{"type":"ACTION_ERROR","payload":{"message":"Non valida"}}')
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "action_rejected") > 0))
	assert_eq(get_signal_parameters(svc, "action_rejected")[0], "Non valida")
	assert_true(svc.can_act)
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("GAME_ACTION"), 1) # nessun reinvio


func test_new_state_reenables_and_updates_prompt() -> void:
	await _go_live()
	svc.send_action({"type": "PASS_PRIORITY"})
	var d: Dictionary = JSON.parse_string(_fixture())
	d["sequenceNumber"] = 5676132
	d["pendingAction"]["promptVersion"] = 2
	d["pendingAction"]["type"] = "PRIORITY"
	watch_signals(svc)
	server.send_all('{"type":"GAME_STATE","payload":%s}' % JSON.stringify(d))
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "prompt_changed") > 0))
	assert_eq(svc.prompt.prompt_version, 2)
	assert_true(svc.can_act)


func test_reconnect_uses_since_seq_and_no_resend() -> void:
	await _go_live()
	svc.send_action({"type": "PASS_PRIORITY"})
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") > 0))
	watch_signals(svc)
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return main.count_of("GAME_ATTACH") == 2))
	assert_has(get_signal_parameters(svc, "connection_changed", 0), "reconnecting")
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") == 2))
	var att: Dictionary = server.received.filter(func(r): return r["type"] == "ATTACH")[1]
	assert_eq(int(att["payload"]["sinceSeq"]), 1798382338805017, "seq dell'involucro, non sequenceNumber")
	assert_true(await _wait_for(func(): return svc.status == "live"))
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("GAME_ACTION"), 1)
	assert_eq(main.count_of("GAME_ACTION"), 0)


func test_game_over_match_end() -> void:
	await _go_live()
	watch_signals(svc)
	server.send_all('{"type":"GAME_OVER","payload":{"winner":"0","matchScore":{"isMatchOver":true}}}')
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "game_over") > 0))
	assert_eq(svc.status, "ended")
	assert_false(svc.can_act)
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)


func test_game_over_not_match_end_continues() -> void:
	await _go_live()
	watch_signals(svc)
	server.send_all('{"type":"GAME_OVER","payload":{"matchScore":{"isMatchOver":false}}}')
	await get_tree().create_timer(0.4).timeout
	assert_signal_not_emitted(svc, "game_over")
	assert_eq(svc.status, "live")


func test_match_over_on_main_socket_after_concede_match() -> void:
	await _go_live()
	watch_signals(svc)
	svc.concede_match()
	assert_eq(main.count_of("GAME_ACTION"), 1)
	var p: Dictionary = main.sent[main.sent.size() - 1]["payload"]
	assert_eq(p["type"], "CONCEDE_MATCH")
	assert_false(p.has("promptVersion"))
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}})
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)
	assert_eq(svc.status, "ended")


func _four_refusals() -> Array:
	return [{"refused": "not_here"}, {"refused": "not_here"},
		{"refused": "act_expired"}, {"refused": "not_here"}]


func test_refused_without_main_stream_ends_with_reason() -> void:
	svc.main_wait_timeout = 0.3
	watch_signals(svc)
	main.ticket_replies = _four_refusals()
	svc.attach("m1")
	assert_true(await _wait_for(func(): return svc.status == "ended"))
	assert_eq(main.count_of("GAME_ATTACH"), 4) # primo tentativo + 3 ripetizioni
	assert_ne(svc.end_reason, "")
	assert_signal_not_emitted(svc, "action_rejected")
	assert_eq(server.connection_count, 0)


func test_refused_falls_back_to_main_socket() -> void:
	svc.user_name = "Player A"
	main.ticket_replies = _four_refusals()
	svc.attach("m1")
	assert_true(await _wait_for(func(): return svc._main_only))
	assert_eq(server.connection_count, 0)
	watch_signals(svc)
	var d: Dictionary = JSON.parse_string(_fixture())
	main.emit_env("GAME_STATE", d)
	assert_signal_emitted(svc, "state_changed")
	assert_eq(svc.status, "live")
	assert_true(svc.can_act)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_eq(main.count_of("GAME_ACTION"), 1)
	var pl: Dictionary = main.sent[main.sent.size() - 1]["payload"]
	assert_eq(int(pl["promptVersion"]), svc.prompt.prompt_version)
	# eventi: dedup, e filtro per matchId
	main.emit_env("GAME_EVENT", {"type": "E", "sequenceNumber": 1})
	main.emit_env("GAME_EVENT", {"type": "E", "sequenceNumber": 1})
	main.emit_env("GAME_EVENT", {"type": "E", "sequenceNumber": 2}, "altro")
	assert_eq(get_signal_emit_count(svc, "event_received"), 1)


func test_action_error_on_main_socket_reenables_prompt() -> void:
	await _go_live(false)
	svc.send_action({"type": "PASS_PRIORITY"})
	assert_false(svc.can_act)
	watch_signals(svc)
	main.emit_env("ACTION_ERROR", {"message": "x"}, "altro")
	assert_signal_not_emitted(svc, "action_rejected")
	main.emit_env("ACTION_ERROR", {"message": "Respinta"})
	assert_eq(get_signal_parameters(svc, "action_rejected")[0], "Respinta")
	assert_true(svc.can_act)


func test_resume_does_not_duplicate_events() -> void:
	await _go_live()
	watch_signals(svc)
	server.send_all('{"type":"GAME_EVENT","payload":{"type":"E","sequenceNumber":1}}')
	server.send_all('{"type":"GAME_EVENT","payload":{"type":"E","sequenceNumber":2}}')
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "event_received") == 2))
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"audience":"0","acts":true}}',
		'{"type":"GAME_STATE","payload":%s}' % _fixture(),
		'{"type":"GAME_EVENT","payload":{"type":"E","sequenceNumber":1}}',
		'{"type":"GAME_EVENT","payload":{"type":"E","sequenceNumber":2}}',
		'{"type":"GAME_EVENT","payload":{"type":"E","sequenceNumber":3}}',
		'{"type":"GAME_EVENT","payload":{"type":"NO_SEQ"}}']
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "event_received") >= 4))
	await get_tree().create_timer(0.3).timeout
	assert_eq(get_signal_emit_count(svc, "event_received"), 4) # 1, 2, 3 e quello senza sequenceNumber


func test_double_send_is_refused() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_false(svc.send_action({"type": "PASS_PRIORITY"}))
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("GAME_ACTION"), 1)


func test_send_while_reconnecting_does_not_fall_back_to_main() -> void:
	await _go_live()
	main.ticket_replies = []
	server.drop_all()
	assert_true(await _wait_for(func(): return svc.status == "reconnecting"))
	assert_false(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_eq(main.count_of("GAME_ACTION"), 0)
	assert_eq(server.count_of("GAME_ACTION"), 0)
	# L'abbandono va sempre sul principale (dal vivo: sul socket di partita `not_direct`).
	assert_true(svc.concede_game())
	assert_eq(main.count_of("GAME_ACTION"), 1)
	assert_eq(server.count_of("GAME_ACTION"), 0)


func test_main_socket_blip_does_not_end_match() -> void:
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"audience":"0","acts":true}}',
		'{"type":"GAME_STATE","payload":%s}' % _fixture()]
	main.open = false
	main.ticket_replies = [_ticket()]
	svc.attach("m1")
	await get_tree().create_timer(0.6).timeout
	assert_ne(svc.status, "ended")
	assert_eq(svc.end_reason, "")
	main.open = true
	main.ready_changed.emit(true)
	assert_true(await _wait_for(func(): return svc.status == "live"))


func test_main_socket_blip_without_signal_polls() -> void:
	svc.main_poll_interval = 0.1
	var plain := PlainMain.new()
	plain.ticket = _ticket()
	plain.cell_origin = server.origin()
	svc.configure(plain)
	server.replies["ATTACH"] = ['{"type":"ATTACHED","payload":{"audience":"0","acts":true}}']
	svc.attach("m1")
	await get_tree().create_timer(0.35).timeout
	assert_ne(svc.status, "ended")
	plain.open = true
	assert_true(await _wait_for(func(): return svc.status == "live"))


func test_attach_resets_previous_session() -> void:
	await _go_live()
	svc.attach("m2")
	assert_eq(svc.local_seat, -1)
	assert_false(svc.acts)
	assert_null(svc.state)
	assert_eq(svc.audience, "")


func test_concede_match_returns_bool() -> void:
	await _go_live()
	assert_true(svc.concede_match())
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}})
	assert_false(svc.concede_match())
	assert_eq(svc.end_reason, "")


func test_refused_then_success() -> void:
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"audience":"0","acts":true}}',
		'{"type":"GAME_STATE","payload":%s}' % _fixture()]
	main.ticket_replies = [{"refused": "not_here"}, _ticket()]
	svc.attach("m1")
	assert_true(await _wait_for(func(): return svc.status == "live"))
	assert_eq(main.count_of("GAME_ATTACH"), 2)


func test_concede_game_uses_game_number_and_is_not_resent_after_reconnect() -> void:
	await _go_live()
	var d: Dictionary = JSON.parse_string(_fixture())
	d["sequenceNumber"] = 5676140
	d["matchScore"]["gameNumber"] = 2
	server.send_all('{"type":"GAME_STATE","payload":%s}' % JSON.stringify(d))
	assert_true(await _wait_for(func(): return svc.state.sequence_number == 5676140))
	svc.concede_game()
	assert_eq(main.count_of("GAME_ACTION"), 1, "CONCEDE sul principale, come il sito")
	var p: Dictionary = main.sent[main.sent.size() - 1]["payload"]
	assert_eq(p["type"], "CONCEDE")
	assert_eq(p["matchId"], "m1")
	assert_eq(int(p["numberValue"]), 2)
	assert_false(p.has("promptVersion"))
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") == 2))
	await get_tree().create_timer(0.4).timeout
	assert_eq(server.count_of("GAME_ACTION"), 0)
	assert_eq(main.count_of("GAME_ACTION"), 1, "mai reinviato")


func _enter_main_only() -> void:
	main.ticket_replies = _four_refusals()
	svc.attach("m1")
	assert_true(await _wait_for(func(): return svc._main_only))


func test_main_only_ignores_other_match_and_missing_id() -> void:
	await _enter_main_only()
	watch_signals(svc)
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "altro")
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "")
	assert_signal_not_emitted(svc, "state_changed")
	# il posto si ricava dal nome utente (audience sconosciuta sul principale)
	svc.local_seat = 0
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()))
	assert_signal_emitted(svc, "state_changed")
	assert_true(svc.can_act)


func test_other_match_game_over_does_not_close_this_one() -> void:
	await _go_live()
	watch_signals(svc)
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}}, "altro")
	assert_signal_not_emitted(svc, "game_over")
	assert_eq(svc.status, "live")


func test_main_only_timeout_not_fooled_by_old_state() -> void:
	await _go_live()
	assert_not_null(svc.state) # stato vecchio presente
	svc.main_wait_timeout = 0.3
	main.ticket_replies = _four_refusals()
	server.drop_all()
	assert_true(await _wait_for(func(): return svc.status == "ended"))
	assert_ne(svc.end_reason, "")


func test_main_action_error_ignored_when_acts() -> void:
	await _go_live(true)
	svc.send_action({"type": "PASS_PRIORITY"})
	watch_signals(svc)
	main.emit_env("ACTION_ERROR", {"message": "x"})
	assert_signal_not_emitted(svc, "action_rejected")
	assert_false(svc.can_act)


func test_action_error_after_exempt_action_does_not_reenable() -> void:
	await _go_live()
	svc.send_action({"type": "PASS_PRIORITY"})
	svc.concede_game() # ultima azione esente
	server.send_all('{"type":"ACTION_ERROR","payload":{"message":"x"}}')
	await get_tree().create_timer(0.3).timeout
	assert_false(svc.can_act)


func test_action_error_for_superseded_prompt_does_not_reenable() -> void:
	await _go_live()
	svc.send_action({"type": "PASS_PRIORITY"})
	var d: Dictionary = JSON.parse_string(_fixture())
	d["sequenceNumber"] = 5676200
	d["pendingAction"]["promptVersion"] = 9
	server.send_all('{"type":"GAME_STATE","payload":%s}' % JSON.stringify(d))
	assert_true(await _wait_for(func(): return svc.prompt.prompt_version == 9))
	svc.can_act = false # simula: risposta alla nuova richiesta già in volo non c'è, ma l'errore è della vecchia
	server.send_all('{"type":"ACTION_ERROR","payload":{"message":"x"}}')
	await get_tree().create_timer(0.3).timeout
	assert_false(svc.can_act)


func test_duplicate_game_started_does_not_clear_seen() -> void:
	await _go_live()
	watch_signals(svc)
	main_events_via_game([
		{"type": "GAME_STARTED", "sequenceNumber": 1},
		{"type": "E", "sequenceNumber": 2},
		{"type": "GAME_STARTED", "sequenceNumber": 1},
		{"type": "E", "sequenceNumber": 2}])
	assert_true(await _wait_for(func(): return get_signal_emit_count(svc, "event_received") >= 2))
	await get_tree().create_timer(0.3).timeout
	assert_eq(get_signal_emit_count(svc, "event_received"), 2)


func main_events_via_game(evs: Array) -> void:
	for e in evs:
		server.send_all('{"type":"GAME_EVENT","payload":%s}' % JSON.stringify(e))


func test_concede_game_returns_bool() -> void:
	await _go_live()
	assert_true(svc.concede_game())
	main.open = false
	assert_false(svc.concede_game(), "principale chiuso: non inviato")
	main.open = true
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}})
	assert_false(svc.concede_game(), "partita finita")


## Dal vivo (Task 18): SIDEBOARD_SUBMIT sul socket di partita riceve ACTION_ERROR `not_direct`
## (retryOnMain); sul principale è accettato. Va sempre sul principale, con il promptVersion.
func test_sideboard_submit_goes_on_main() -> void:
	await _go_live()
	assert_true(svc.send_action(GameActions.sideboard_submit([0, 1])))
	assert_eq(main.count_of("GAME_ACTION"), 1)
	var p: Dictionary = main.sent[main.sent.size() - 1]["payload"]
	assert_eq(p["type"], "SIDEBOARD_SUBMIT")
	assert_eq(p["matchId"], "m1")
	assert_eq(int(p["promptVersion"]), svc.prompt.prompt_version)
	await get_tree().create_timer(0.2).timeout
	assert_eq(server.count_of("GAME_ACTION"), 0)
	assert_true(svc.acts, "le altre azioni restano sul socket di partita")


## Dal vivo (Task 18): nella gara 2 di un al meglio di 3 il socket di partita rispondeva
## ACTION_ERROR {code: "act_expired", retryOnMain: true}. Come il sito: `acts` decade e le azioni
## successive vanno sul principale, lo stato continua dal socket di partita. Nessun reinvio
## automatico (il sito lo fa, i Global Constraints no) e la partita non si chiude per l'attesa
## del principale.
func test_retry_on_main_switches_route_without_resending() -> void:
	svc.main_wait_timeout = 0.2
	await _go_live()
	watch_signals(svc)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	server.send_all('{"type":"ACTION_ERROR","payload":{"actionId":"a1","code":"act_expired","retryOnMain":true}}')
	assert_true(await _wait_for(func(): return svc.can_act))
	assert_signal_emitted(svc, "action_rejected")
	assert_false(svc.acts)
	await get_tree().create_timer(0.5).timeout
	assert_eq(svc.status, "live", "nessuna chiusura per mancanza di stato dal principale")
	assert_eq(svc.end_reason, "")
	assert_eq(main.count_of("GAME_ACTION"), 0, "nessun reinvio automatico")
	assert_eq(server.count_of("GAME_ACTION"), 1)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_eq(main.count_of("GAME_ACTION"), 1, "la nuova risposta va sul principale")
	assert_eq(int(main.sent[main.sent.size() - 1]["payload"]["promptVersion"]), svc.prompt.prompt_version)
	# Lo stato continua dal socket di partita; quello del principale è un duplicato.
	var d: Dictionary = JSON.parse_string(_fixture())
	d["sequenceNumber"] = 777
	d["pendingAction"]["promptVersion"] = 50
	main.emit_env("GAME_STATE", d, "m1", 10)
	assert_ne(svc.state.sequence_number, 777, "principale ignorato")
	server.send_all('{"type":"GAME_STATE","seq":1798382338805099,"payload":%s}' % JSON.stringify(d))
	assert_true(await _wait_for(func(): return svc.state.sequence_number == 777))
	assert_eq(svc.prompt.prompt_version, 50)
	assert_true(svc.can_act)


## Il rifiuto di un'azione partita dal principale (SIDEBOARD_SUBMIT) arriva sul principale anche
## con acts true: la finestra deve riattivarsi.
func test_main_action_error_after_via_main_action_reenables() -> void:
	await _go_live()
	watch_signals(svc)
	assert_true(svc.send_action(GameActions.sideboard_submit([0])))
	assert_false(svc.can_act)
	main.emit_env("ACTION_ERROR", {"message": "Deck non valido"})
	assert_true(svc.can_act)
	assert_signal_emitted_with_parameters(svc, "action_rejected", ["Deck non valido"])


## Come il sito: dopo ATTACHED, GAME_ATTACH_STATE sul principale; ogni acts_refresh_interval un
## GAME_ATTACH sul principale, il ticket va al socket di partita con REFRESH e REFRESHED aggiorna acts.
func test_acts_refresh_cycle() -> void:
	svc.acts_refresh_interval = 0.3
	await _go_live()
	assert_true(await _wait_for(func(): return main.count_of("GAME_ATTACH_STATE") == 1))
	main.ticket_replies = [{"path": "/play/x/ws", "ticket": "tk2", "expiresAt": 2}]
	assert_true(await _wait_for(func(): return main.count_of("GAME_ATTACH") == 2))
	assert_true(await _wait_for(func(): return server.count_of("REFRESH") == 1))
	var r: Dictionary = server.received.filter(func(m): return m["type"] == "REFRESH")[0]
	assert_eq(r["payload"]["ticket"], "tk2")
	assert_eq(server.count_of("ATTACH"), 1, "nessun nuovo socket")
	server.send_all('{"type":"REFRESHED","payload":{"acts":false}}')
	assert_true(await _wait_for(func(): return not svc.acts))
	assert_eq(svc.status, "live")


## Dopo una riconnessione del principale (dal vivo poi `act_expired`): GAME_ATTACH_STATE e rinnovo
## immediato di acts, anche se era già decaduto.
func test_main_reconnect_refreshes_acts() -> void:
	svc.acts_refresh_interval = 0.0
	await _go_live()
	svc.acts = false
	main.ticket_replies = [{"path": "/play/x/ws", "ticket": "tk3", "expiresAt": 2}]
	main.ready_changed.emit(false)
	main.ready_changed.emit(true)
	assert_eq(main.count_of("GAME_ATTACH_STATE"), 2)
	assert_true(await _wait_for(func(): return server.count_of("REFRESH") == 1))
	server.send_all('{"type":"REFRESHED","payload":{"acts":true}}')
	assert_true(await _wait_for(func(): return svc.acts))
	assert_eq(server.count_of("ATTACH"), 1)


## Fix round 2: dopo GAME_OVER il rinnovo di acts si ferma.
func test_no_refresh_after_game_over() -> void:
	svc.acts_refresh_interval = 0.2
	await _go_live()
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}})
	assert_eq(svc.status, "ended")
	await get_tree().create_timer(0.6).timeout
	assert_eq(main.count_of("GAME_ATTACH"), 1, "solo l'aggancio iniziale")


## Un ticket di rinnovo rifiutato toglie acts e non genera altri GAME_ATTACH.
func test_refused_refresh_ticket_stops_refresh() -> void:
	svc.acts_refresh_interval = 0.2
	await _go_live()
	main.ticket_replies = [{"refused": "not_here"}]
	assert_true(await _wait_for(func(): return main.count_of("GAME_ATTACH") == 2))
	assert_true(await _wait_for(func(): return not svc.acts))
	await get_tree().create_timer(0.6).timeout
	assert_eq(main.count_of("GAME_ATTACH"), 2)
	assert_eq(server.count_of("REFRESH"), 0)
	assert_eq(svc.status, "live")


## Principale non pronto: SIDEBOARD_SUBMIT non parte e la decisione resta attiva (nessun reinvio).
func test_sideboard_submit_with_main_not_ready_keeps_decision() -> void:
	await _go_live()
	main.open = false
	var pv := svc.prompt.prompt_version
	assert_false(svc.send_action(GameActions.sideboard_submit([0])))
	assert_true(svc.can_act)
	assert_eq(svc.prompt.prompt_version, pv)
	main.open = true
	await get_tree().create_timer(0.2).timeout
	assert_eq(main.count_of("GAME_ACTION"), 0, "nessun invio automatico al ritorno")


## Con il socket principale reale: GAME_ATTACH chiesto durante l'handshake non si perde, parte dopo
## il ready (punto rimandato dal Task 6).
func test_game_attach_during_handshake_sent_after_ready() -> void:
	var gw := FakeWsServer.new()
	var cell := FakeWsServer.new()
	add_child_autofree(gw)
	add_child_autofree(cell)
	gw.start()
	cell.start()
	gw.replies["HELLO"] = [JSON.stringify({"type": "MOVE", "payload": {"to": "c1", "cell": "c1",
		"host": cell.host(), "origin": cell.origin(), "ticket": "tk1"}})]
	cell.replies["HELLO"] = [
		JSON.stringify({"type": "REAUTH_OK", "payload": {"expiresAt": 1, "cellCredential": {"cell": "c1", "origin": cell.origin(), "bearer": "b"}}}),
		JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}}),
	]
	var sock := EndstepSocket.new()
	sock.base_url = gw.origin()
	sock.ws_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a", "gw": "c1"}
	sock.backoff = [0.1]
	add_child_autofree(sock)
	var ms := MatchService.new()
	ms.ticket_timeout = 0.0
	add_child_autofree(ms)
	ms.configure(sock)
	sock.connect_gateway(CookieJar.new())
	ms.attach("m1") # socket ancora in handshake: send restituisce false
	assert_ne(sock.state, "ready")
	assert_true(await _wait_for(func(): return cell.count_of("GAME_ATTACH") == 1))
	assert_eq(gw.count_of("GAME_ATTACH"), 0, "niente sul gateway")
	await get_tree().create_timer(0.3).timeout
	assert_eq(cell.count_of("GAME_ATTACH"), 1, "una volta sola")


# --- review finale ------------------------------------------------------------------------------

## I1: dopo il riaggancio il server rimanda lo stesso seq (stato ignorato): can_act va ricalcolato
## all'ATTACHED, altrimenti ogni clic resta bloccato.
func test_reattach_with_same_seq_restores_can_act() -> void:
	await _go_live()
	assert_true(svc.can_act)
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return svc.status == "reconnecting"))
	assert_false(svc.can_act)
	assert_true(await _wait_for(func(): return svc.status == "live"))
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") == 2))
	await get_tree().create_timer(0.2).timeout
	assert_true(svc.can_act, "stesso seq: stato scartato ma diritto di agire ripristinato")
	assert_eq(server.count_of("RESYNC"), 0, "senza azione persa nessun RESYNC")


## I1 e fix del Task 1 (fase 3): risposta inviata e connessione caduta prima di qualsiasi stato.
## Se il server non l'ha ricevuta, dopo il riaggancio lo stato arriva con lo stesso seq: un solo
## RESYNC, il cui stato vale anche con lo stesso seq, riapre la richiesta. Nessun reinvio.
func test_reattach_same_seq_after_lost_action_reopens_after_resync() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	main.ticket_replies = [_ticket()]
	var reopened := []
	svc.prompt_changed.connect(func(_p): reopened.append(svc.prompt_reopened))
	server.drop_all()
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") == 2))
	assert_true(await _wait_for(func(): return svc.can_act))
	assert_eq(svc._last_seq, BASE_SEQ, "stesso seq")
	assert_eq(reopened, [true])
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("RESYNC"), 1, "un solo RESYNC")
	assert_eq(server.count_of("GAME_ACTION"), 1, "nessun reinvio")
	assert_eq(main.count_of("GAME_ACTION"), 0)


## Come sopra, ma l'ATTACH non porta nessuno stato: lo stato arriva solo come risposta al RESYNC.
func test_reattach_without_state_after_lost_action_resyncs() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"matchId":"m1","audience":"0","engine":"forge","acts":true}}']
	server.replies["RESYNC"] = ['{"type":"GAME_STATE","seq":%d,"payload":%s}' % [BASE_SEQ, _fixture()]]
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return server.count_of("RESYNC") == 1))
	assert_true(await _wait_for(func(): return svc.can_act))
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("RESYNC"), 1)
	assert_eq(server.count_of("GAME_ACTION"), 1)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}), "nuova scelta dell'utente")
	assert_false(svc.send_action({"type": "PASS_PRIORITY"}))


## Solo principale: risposta partita dal principale, che cade e torna. Un PING "action_lost", la cui
## risposta vale anche con lo stesso seq, riapre la richiesta. Nessun reinvio.
func test_main_only_lost_action_pings_and_reopens_same_seq() -> void:
	svc.resync_jitter_ms = 0
	await _enter_main_only()
	svc.local_seat = 0
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "m1", 50)
	assert_true(svc.can_act)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_eq(main.count_of("GAME_ACTION"), 1)
	var pings := main.count_of("PING")
	main.ready_changed.emit(false)
	main.ready_changed.emit(true)
	assert_true(await _wait_for(func(): return main.count_of("PING") == pings + 1))
	var p: Dictionary = main.sent.filter(func(m): return m["type"] == "PING").back()["payload"]
	assert_eq(p["cause"], "action_lost")
	assert_eq(int(p["seq"]), 50)
	var reopened := []
	svc.prompt_changed.connect(func(_p): reopened.append(svc.prompt_reopened))
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "m1", 50)
	assert_true(svc.can_act)
	assert_eq(reopened, [true])
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "m1", 50)
	assert_eq(reopened, [true], "lo stesso seq vale una volta sola")
	assert_eq(main.count_of("GAME_ACTION"), 1, "nessun reinvio")


## Senza azione persa la riconnessione del principale non manda PING.
func test_main_only_reconnect_without_lost_action_no_ping() -> void:
	svc.resync_jitter_ms = 0
	await _enter_main_only()
	svc.local_seat = 0
	main.emit_env("GAME_STATE", JSON.parse_string(_fixture()), "m1", 50)
	assert_true(await _wait_for(func(): return main.count_of("PING") >= 1))
	var pings := main.count_of("PING")
	main.ready_changed.emit(false)
	main.ready_changed.emit(true)
	await get_tree().create_timer(0.2).timeout
	assert_eq(main.count_of("PING"), pings)


func _attach_states() -> Array:
	return main.sent.filter(func(s): return s["type"] == "GAME_ATTACH_STATE") \
		.map(func(s): return s["payload"]["attached"])


## I2: come il sito, GAME_ATTACH_STATE attached:false quando il socket di partita si chiude.
func test_game_socket_close_sends_attached_false() -> void:
	await _go_live()
	main.ticket_replies = [_ticket()]
	server.drop_all()
	assert_true(await _wait_for(func(): return svc.status == "reconnecting"))
	assert_eq(_attach_states(), [true, false])
	assert_true(await _wait_for(func(): return _attach_states().size() == 3))
	assert_eq(_attach_states(), [true, false, true], "di nuovo agganciato")


## I2: GAME_OVER di fine match: socket di partita chiuso e attached:false, come il sito.
func test_match_end_sends_attached_false() -> void:
	await _go_live()
	main.emit_env("GAME_OVER", {"matchScore": {"isMatchOver": true}})
	assert_eq(_attach_states(), [true, false])


## I2: passando al solo principale si chiede subito lo stato (PING di risincronizzazione).
func test_main_only_requests_resync() -> void:
	svc.resync_jitter_ms = 0
	await _enter_main_only()
	assert_true(await _wait_for(func(): return main.count_of("PING") == 1))
	var p: Dictionary = main.sent.filter(func(s): return s["type"] == "PING")[0]["payload"]
	assert_eq(p["matchId"], "m1")
	assert_eq(p["cause"], "main_only")


## I3: ATTACH del principale (dopo la sua riconnessione) con un GAME_OVER tra i frames.
func test_main_attach_frames_deliver_game_over() -> void:
	await _go_live()
	watch_signals(svc)
	main.emit_env("ATTACH", {"matchId": "m1", "fromSeq": 1, "headSeq": 5, "frames": [
		{"type": "GAME_STATE", "matchId": "m1", "seq": 4, "payload": JSON.parse_string(_fixture())},
		{"type": "GAME_OVER", "matchId": "m1", "seq": 5,
			"payload": {"winnerId": "1", "matchScore": {"isMatchOver": true}}},
	]})
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)
	assert_eq(get_signal_parameters(svc, "game_over")[0]["winnerId"], "1")
	assert_eq(svc.status, "ended")
	assert_eq(svc.end_reason, "")


## I3: in solo principale gli stati dei frames si applicano col filtro sul seq.
func test_main_attach_frames_apply_states_in_main_only() -> void:
	await _enter_main_only()
	svc.local_seat = 0
	watch_signals(svc)
	var d: Dictionary = JSON.parse_string(_fixture())
	main.emit_env("ATTACH", {"matchId": "m1", "frames": [
		{"type": "GAME_STATE", "matchId": "m1", "seq": 7, "payload": d},
		{"type": "GAME_STATE", "matchId": "m1", "seq": 6, "payload": d},
		{"type": "GAME_STATE", "matchId": "altro", "seq": 9, "payload": d},
	]})
	assert_eq(get_signal_emit_count(svc, "state_changed"), 1)
	assert_eq(svc.status, "live")


## I3: chiusura 1001 (gameEnded) del socket di partita: non è una perdita di connessione. Niente
## "Reconnecting…" né nuovo GAME_ATTACH; si passa al principale e la fine arriva da lì.
func test_game_socket_close_1001_waits_for_game_over() -> void:
	await _close_waits_for_game_over(1001)


## Come il sito anche 1000 (chiusura normale): nessun riaggancio.
func test_game_socket_close_1000_waits_for_game_over() -> void:
	await _close_waits_for_game_over(1000)


func _close_waits_for_game_over(code: int) -> void:
	svc.resync_jitter_ms = 0
	await _go_live()
	watch_signals(svc)
	server.drop_all(code)
	assert_true(await _wait_for(func(): return main.count_of("PING") == 1))
	assert_ne(svc.status, "reconnecting")
	assert_eq(main.count_of("GAME_ATTACH"), 1, "nessun nuovo aggancio")
	assert_eq(_attach_states(), [true, false])
	main.emit_env("GAME_OVER", {"winnerId": "0", "matchScore": {"isMatchOver": true}})
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)
	assert_eq(svc.end_reason, "")


## I3: REPLAY_READY della partita senza GAME_OVER visto: il match è finito.
func test_replay_ready_ends_match() -> void:
	await _go_live()
	watch_signals(svc)
	main.emit_env("REPLAY_READY", {"matchId": "altro", "replayId": "r0"}, "")
	assert_signal_not_emitted(svc, "game_over")
	main.emit_env("REPLAY_READY", {"matchId": "m1", "replayId": "r1"}, "")
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)
	assert_eq(get_signal_parameters(svc, "game_over")[0]["replayId"], "r1")
	assert_eq(svc.status, "ended")
	assert_eq(svc.end_reason, "")
	main.emit_env("REPLAY_READY", {"matchId": "m1", "replayId": "r1"}, "")
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)


## I3: GAME_OVER senza matchId sul principale: vale solo se è la stessa partita (gameId).
func test_game_over_without_id_checks_game_id() -> void:
	await _go_live()
	watch_signals(svc)
	main.emit_env("GAME_OVER", {"gameId": "un-altro", "matchScore": {"isMatchOver": true}}, "")
	assert_signal_not_emitted(svc, "game_over")
	main.emit_env("GAME_OVER", {"gameId": svc.state.game_id, "matchScore": {"isMatchOver": true}}, "")
	assert_eq(get_signal_emit_count(svc, "game_over"), 1)


## I3: GAME_GONE (il sito lo ricava dall'header x-endstep-game-gone di /me/live): fine con il motivo.
func test_game_gone_ends_with_reason() -> void:
	await _go_live()
	main.emit_env("GAME_GONE", {"matchId": "altro"}, "")
	assert_eq(svc.status, "live")
	main.emit_env("GAME_GONE", {"matchId": "m1"}, "")
	assert_eq(svc.status, "ended")
	assert_ne(svc.end_reason, "")


## M1: un'azione esente (SET_PHASE_STOPS) non cancella la versione dell'ultima risposta: il suo
## rifiuto riattiva la richiesta.
func test_exempt_action_keeps_last_action_version() -> void:
	await _go_live(false)
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	svc.set_phase_stops(["MAIN1"], [])
	main.emit_env("ACTION_ERROR", {"message": "Respinta"})
	assert_true(svc.can_act)


## M2: il socket principale liberato prima del servizio (logout) non fa cadere _exit_tree.
func test_exit_tree_with_freed_main() -> void:
	var node_main := Node.new()
	node_main.add_user_signal("message", [{"name": "type"}, {"name": "payload"}])
	var ms := MatchService.new()
	add_child(ms)
	ms._main = node_main
	ms.match_id = "m1"
	node_main.free()
	remove_child(ms)
	assert_null(ms._main, "_exit_tree lascia _main a null")
	ms.free()
	assert_engine_error_count(0, "nessun errore del motore")


# --- GAME_DELTA sul socket di partita (come il sito, `oe`) -----------------------------------------

const BASE_SEQ := 1798382338805017


func _game_delta(base: int, seq: int, turn: int) -> String:
	return JSON.stringify({"type": "GAME_DELTA", "seq": seq, "payload": {"baseSeq": base, "hashV": 2,
		"patch": {"state": {"turnNumber": turn}}, "pendingAction": {"type": "PRIORITY", "promptVersion": 100 + turn}}})


func test_game_socket_delta_chain_applied_without_requests() -> void:
	await _go_live()
	watch_signals(svc)
	server.send_all(_game_delta(BASE_SEQ, BASE_SEQ + 1, 7))
	server.send_all(_game_delta(BASE_SEQ + 1, BASE_SEQ + 2, 8))
	server.send_all(_game_delta(BASE_SEQ, BASE_SEQ + 1, 99)) # vecchio: ignorato
	assert_true(await _wait_for(func(): return svc.state.turn_number == 8))
	await get_tree().create_timer(0.3).timeout
	assert_eq(svc.state.turn_number, 8)
	assert_eq(svc.prompt.prompt_version, 108)
	assert_true(svc.can_act)
	assert_eq(server.count_of("RESYNC"), 0)
	assert_eq(main.count_of("PING"), 0)


func test_game_socket_bad_base_one_resync_with_limit() -> void:
	await _go_live()
	server.send_all(_game_delta(5, BASE_SEQ + 1, 7))
	server.send_all(_game_delta(6, BASE_SEQ + 2, 8))
	server.send_all(_game_delta(7, BASE_SEQ + 3, 9))
	assert_true(await _wait_for(func(): return server.count_of("RESYNC") >= 1))
	await get_tree().create_timer(0.3).timeout
	assert_eq(server.count_of("RESYNC"), 1, "al massimo uno ogni 3 s")
	assert_eq(main.count_of("PING"), 0)
	# Lo stato completo (anche con lo stesso seq) chiude la richiesta; poi un nuovo buco ne chiede un'altra.
	var d: Dictionary = JSON.parse_string(_fixture())
	d["turnNumber"] = 42
	server.send_all(JSON.stringify({"type": "GAME_STATE", "seq": BASE_SEQ, "payload": d}))
	assert_true(await _wait_for(func(): return svc.state.turn_number == 42))
	server.send_all(_game_delta(9, BASE_SEQ + 5, 10))
	assert_true(await _wait_for(func(): return server.count_of("RESYNC") == 2))


## Come il sito: dopo 3 RESYNC senza stato completo si lascia il socket di partita (solo principale).
func test_game_socket_resync_gives_up_after_three() -> void:
	svc.game_resync_interval_ms = 100
	svc.resync_jitter_ms = 0
	await _go_live()
	for i in 4:
		server.send_all(_game_delta(5, BASE_SEQ + 1 + i, 7))
		await get_tree().create_timer(0.2).timeout
	assert_true(await _wait_for(func(): return svc._main_only))
	assert_eq(server.count_of("RESYNC"), 3)
	assert_eq(_attach_states(), [true, false])
	assert_true(await _wait_for(func(): return main.count_of("PING") == 1), "stato chiesto sul principale")


## Azione inviata e socket di partita caduto prima di qualsiasi stato: dopo il riaggancio arriva uno
## stato nuovo con la stessa richiesta (stesso promptVersion), quindi l'azione è andata persa. La
## richiesta si riattiva e si riannuncia; l'azione non si reinvia.
func test_action_lost_on_disconnect_reenables_prompt_after_reconnect() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	assert_false(svc.can_act)
	var pv := svc.prompt.prompt_version
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"matchId":"m1","audience":"0","engine":"forge","acts":true}}',
		'{"type":"GAME_STATE","seq":%d,"payload":%s}' % [BASE_SEQ + 1, _fixture()],
	]
	main.ticket_replies = [_ticket()]
	watch_signals(svc)
	var reopened := []
	svc.prompt_changed.connect(func(_p): reopened.append(svc.prompt_reopened))
	server.drop_all()
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") == 2))
	assert_true(await _wait_for(func(): return svc._last_seq == BASE_SEQ + 1))
	assert_eq(svc.prompt.prompt_version, pv)
	assert_true(svc.can_act)
	assert_signal_emitted(svc, "prompt_changed")
	assert_eq(reopened, [true], "riapertura della stessa richiesta")
	assert_false(svc.prompt_reopened)
	await get_tree().create_timer(0.2).timeout
	assert_eq(server.count_of("GAME_ACTION"), 1, "nessun reinvio")
	assert_eq(main.count_of("GAME_ACTION"), 0)


## Senza caduta della connessione uno stato con la stessa richiesta non la riannuncia.
func test_same_prompt_without_disconnect_not_reannounced() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	watch_signals(svc)
	server.send_all('{"type":"GAME_STATE","seq":%d,"payload":%s}' % [BASE_SEQ + 1, _fixture()])
	assert_true(await _wait_for(func(): return svc._last_seq == BASE_SEQ + 1))
	assert_signal_not_emitted(svc, "prompt_changed")


## Riapertura anche se il testo della richiesta è cambiato (stesso tipo e promptVersion): con
## prompt_changed senza prompt_reopened il controller terrebbe la scelta già inviata.
func test_lost_action_reopens_even_with_changed_message() -> void:
	await _go_live()
	assert_true(svc.send_action({"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") == 1))
	var d: Dictionary = JSON.parse_string(_fixture())
	d["pendingAction"]["message"] = "Altro testo"
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"matchId":"m1","audience":"0","engine":"forge","acts":true}}',
		'{"type":"GAME_STATE","seq":%d,"payload":%s}' % [BASE_SEQ + 1, JSON.stringify(d)],
	]
	main.ticket_replies = [_ticket()]
	var reopened := []
	svc.prompt_changed.connect(func(_p): reopened.append(svc.prompt_reopened))
	server.drop_all()
	assert_true(await _wait_for(func(): return svc._last_seq == BASE_SEQ + 1))
	assert_true(svc.can_act)
	assert_eq(reopened, [true])
	assert_eq(server.count_of("GAME_ACTION"), 1)
