extends GutTest

const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"


func test_loads_header() -> void:
	var r := ReplayFile.load(FIXTURE)
	assert_not_null(r)
	assert_eq(r.header["format"], "endstep-replay")
	assert_eq(r.header["players"].size(), 2)


func test_rejects_non_replay() -> void:
	var r := ReplayFile.load("res://project.godot")
	assert_null(r)


func test_states_follow_diffs() -> void:
	var r := ReplayFile.load(FIXTURE)
	var states := r.states()
	assert_gt(states.size(), 100)
	for s in states:
		assert_eq(s.players.size(), 2)
	# Ultimo stato del primo capitolo: tra lo start e l'end del primo game.
	var in_chapter := false
	var done := false
	var idx := 0
	var last: GameState = null
	for f in r.frames:
		match f.get("k"):
			"key", "diff":
				if in_chapter and not done:
					last = states[idx]
				idx += 1
			"chapter":
				if f.get("edge") == "start" and not done:
					in_chapter = true
				elif f.get("edge") == "end" and in_chapter:
					done = true
	assert_not_null(last)
	var low := false
	for p in last.players:
		if p.life < 20:
			low = true
	assert_true(low)


func test_hidden_cards_stay_hidden() -> void:
	var r := ReplayFile.load(FIXTURE)
	var states := r.states()
	var final: GameState = states[states.size() - 1]
	var seat: int = r.header["seat"]
	var me_name: String = ""
	for pl in r.header["players"]:
		if pl["seat"] == seat:
			me_name = pl["name"]
	var checked := 0
	for p in final.players:
		if p.name == me_name:
			continue
		for c in p.hand:
			checked += 1
			assert_eq(c.name, "Hidden card")
	assert_gt(checked, -1)

