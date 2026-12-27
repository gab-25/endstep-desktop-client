extends GutTest

const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"

var feed: ReplayFeed


func before_each() -> void:
	feed = ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))


func _last_index() -> int:
	return ReplayFile.load(FIXTURE).frames.size() - 1


func test_load_and_timeline() -> void:
	var tl := feed.timeline()
	assert_gt(tl.size(), 10)
	assert_true(feed.is_replay)
	assert_false(feed.can_act)
	assert_eq(feed.local_seat, 1)
	var games := {}
	var last_turn := {}
	for e in tl:
		games[e["game"]] = true
		if last_turn.has(e["game"]):
			assert_gt(e["turn"], last_turn[e["game"]], "turni crescenti")
		last_turn[e["game"]] = e["turn"]
	assert_eq(games.keys(), [1, 2])
	assert_not_null(feed.state)


func test_load_bytes_and_invalid() -> void:
	var f2 := ReplayFeed.new()
	add_child_autofree(f2)
	assert_true(f2.load_bytes(FileAccess.get_file_as_bytes(FIXTURE)))
	assert_false(f2.load_bytes(PackedByteArray([1, 2, 3])))


func test_step_forward_emits_events_and_states() -> void:
	watch_signals(feed)
	feed.step(200)
	assert_gt(get_signal_emit_count(feed, "event_received"), 5)
	assert_gt(get_signal_emit_count(feed, "state_changed"), 3)
	assert_signal_emitted(feed, "position_changed")
	assert_gt(feed.current_position()["frame_index"], 195)


func test_step_back_restores_state_without_events() -> void:
	feed.step(60)
	var seq: int = feed.state.sequence_number
	feed.step(20)
	var later: int = feed.state.sequence_number
	assert_gt(later, seq)
	watch_signals(feed)
	feed.step(-20)
	assert_eq(feed.state.sequence_number, seq)
	assert_signal_not_emitted(feed, "event_received")
	assert_signal_emitted(feed, "state_changed")


## La gara 2 della fixture è breve (solo turno 0): si salta lì e poi al turno 3 della gara 1.
func test_seek_game_2_turn_3() -> void:
	var entry := {}
	for e in feed.timeline():
		if e["game"] == 1 and e["turn"] == 3:
			entry = e
	assert_false(entry.is_empty())
	watch_signals(feed)
	feed.seek(1, 3)
	assert_eq(feed.current_position()["frame_index"], entry["frame_index"])
	assert_eq(feed.state.turn_number, 3)
	assert_signal_not_emitted(feed, "event_received")
	feed.seek(2, 0)
	assert_eq(feed.current_position()["game"], 2)
	assert_eq(feed.state.turn_number, 0)
	feed.seek(1, 2)
	assert_eq(feed.current_position()["game"], 1)
	assert_eq(feed.state.turn_number, 2)
	feed.seek(9, 9)
	assert_eq(feed.current_position()["game"], 1, "turno inesistente: nessun salto")


func test_send_action_rejected() -> void:
	assert_false(feed.send_action({"type": "PASS_PRIORITY"}))


func test_prompt_is_emitted_but_cannot_act() -> void:
	watch_signals(feed)
	feed.step(200)
	assert_signal_emitted(feed, "prompt_changed")
	assert_false(feed.can_act)


func test_play_scales_time_and_caps_gaps() -> void:
	feed.play()
	var start: int = feed.current_position()["frame_index"]
	feed.advance(10.0)
	assert_eq(feed.current_position()["frame_index"], start, "troppo presto per il primo frame")
	# Un'ora reale: la riproduzione arriva alla fine passando sopra le pause lunghe.
	feed.advance(3_600_000.0)
	assert_false(feed.is_playing())
	assert_eq(feed.current_position()["frame_index"], _last_index())


func test_speed_halves_wait() -> void:
	feed.speed = 4.0
	feed.play()
	var s1: int = feed.current_position()["frame_index"]
	feed.advance(5000.0)
	var fast: int = feed.current_position()["frame_index"]
	feed.pause()
	feed.seek(1, 0)
	feed.speed = 1.0
	feed.play()
	feed.advance(5000.0)
	assert_gt(fast, s1)
	assert_gt(fast, feed.current_position()["frame_index"])


func test_game_over_once_and_game_ended_per_game() -> void:
	watch_signals(feed)
	feed.play()
	feed.advance(3_600_000.0)
	assert_eq(get_signal_emit_count(feed, "game_over"), 1)
	assert_eq(get_signal_emit_count(feed, "game_ended"), 1)
	var info: Dictionary = get_signal_parameters(feed, "game_over")[0]
	assert_true(info["matchScore"]["isMatchOver"])
	assert_eq(info["result"], "loss")
	assert_eq(info["game"], 2)
	assert_signal_emitted_with_parameters(feed, "connection_changed", ["ended"])


func test_rewind_after_end_then_play_ends_again() -> void:
	feed.play()
	feed.advance(3_600_000.0)
	assert_false(feed.is_playing())
	feed.step(-3)
	assert_lt(feed.current_position()["frame_index"], _last_index())
	watch_signals(feed)
	feed.play()
	assert_gt(feed.current_position()["frame_index"], 100, "riprende dal punto giusto")
	feed.advance(3_600_000.0)
	assert_eq(get_signal_emit_count(feed, "game_over"), 1)
	assert_signal_emitted_with_parameters(feed, "connection_changed", ["ended"])
	assert_false(feed.is_playing())


func test_play_through_injected_clock() -> void:
	var now := [0]
	feed.clock = func() -> int: return now[0]
	feed.speed = 4.0
	feed.play()
	var start: int = feed.current_position()["frame_index"]
	now[0] = 60_000
	feed._tick()
	assert_gt(feed.current_position()["frame_index"], start)
