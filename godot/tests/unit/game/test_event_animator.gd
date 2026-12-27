extends GutTest

class FakeSfx:
	extends Node
	var played: Array = []
	func play(id: String) -> void:
		played.append(id)


class FakeSettings:
	extends Node
	var speed := 1.0
	var effects := "full"
	func get_value(section: String, key: String) -> Variant:
		if section == "visuals" and key == "animation_speed":
			return speed
		if section == "visuals" and key == "effects":
			return effects
		return null


var sfx: FakeSfx
var settings: FakeSettings
var anim: EventAnimator


func before_each() -> void:
	sfx = FakeSfx.new()
	settings = FakeSettings.new()
	add_child_autofree(sfx)
	add_child_autofree(settings)
	anim = EventAnimator.new()
	anim.sfx = sfx
	anim.settings = settings
	anim.auto_process = false
	add_child_autofree(anim)


func _ev(type: String, extra := {}) -> Dictionary:
	var d := {"type": type, "sequenceNumber": 1, "message": ""}
	d.merge(extra, true)
	return d


func test_maps_events_to_sounds() -> void:
	var evs := [
		_ev("CARD_ZONE_CHANGE", {"fromZone": "Library", "toZone": "Hand", "zoneOwnerIndex": "0"}),
		_ev("LAND_PLAYED", {"cardId": 1, "playerIndex": "0"}),
		_ev("SPELL_CAST", {"cardId": 2, "cardName": "X", "playerIndex": "0"}),
		_ev("SPELL_RESOLVED", {"cardId": 2}),
		_ev("ATTACKERS_DECLARED", {"attackerIds": [3], "amount": 1, "playerIndex": "0"}),
		_ev("BLOCKERS_DECLARED", {"amount": 1, "playerIndex": "1"}),
		_ev("PLAYER_DAMAGED", {"amount": 2, "playerIndex": "1"}),
		_ev("CARD_DAMAGED", {"amount": 2, "targetCardId": 3}),
		_ev("PLAYER_LIFE_CHANGED", {"oldValue": 20, "newValue": 18, "playerIndex": "1"}),
		_ev("PLAYER_LIFE_CHANGED", {"oldValue": 18, "newValue": 20, "playerIndex": "1"}),
		_ev("CARD_COUNTERS", {"cardId": 3, "amount": 1}),
		_ev("SHUFFLE"),
		_ev("CARD_REVEALED", {"cardId": 3}),
		_ev("TURN_BEGAN", {"turnNumber": 2, "playerName": "A"}),
		_ev("GAME_OUTCOME", {"playerIndex": "0"}),
		_ev("MANA_LOG"),
		_ev("CARD_ZONE_CHANGE", {"fromZone": "Hand", "toZone": "Battlefield"}),
	]
	for e in evs:
		anim.enqueue(e)
	anim.advance(100.0)
	assert_eq(sfx.played, ["draw", "land", "cast", "resolve", "attack", "block", "damage", "damage",
		"life_loss", "life_gain", "counter", "shuffle", "reveal", "turn_start", "win"])


func test_unmapped_events_are_ignored() -> void:
	anim.enqueue(_ev("MANA_LOG"))
	anim.enqueue(_ev("TURN_PHASE"))
	assert_eq(anim.pending, 0)
	assert_eq(sfx.played, [])


func test_speed_scales_duration() -> void:
	var e := _ev("SHUFFLE")
	assert_almost_eq(anim.duration_for(e), 0.35, 0.001)
	settings.speed = 2.0
	assert_almost_eq(anim.duration_for(e), 0.175, 0.001)
	settings.effects = "subtle"
	assert_almost_eq(anim.duration_for(e), 0.0875, 0.001)
	anim.enqueue(e)
	anim.enqueue(e)
	assert_almost_eq(anim.remaining_seconds(), 0.175, 0.001)


func test_effects_off_no_tweens() -> void:
	settings.effects = "off"
	anim.enqueue(_ev("TURN_BEGAN", {"turnNumber": 1, "playerName": "A"}))
	anim.enqueue(_ev("SPELL_CAST", {"cardId": 2, "cardName": "X", "playerIndex": "0"}))
	anim.enqueue(_ev("PLAYER_DAMAGED", {"amount": 1, "playerIndex": "0"}))
	anim.advance(0.01)
	assert_eq(anim.tweens_created, 0)
	assert_eq(sfx.played, ["turn_start", "cast", "damage"])
	assert_eq(anim.pending, 0)
	assert_almost_eq(anim.remaining_seconds(), 0.0, 0.0001)


func test_queue_advances_in_time_and_drains() -> void:
	var drained := [0]
	anim.drained.connect(func() -> void: drained[0] += 1)
	anim.enqueue(_ev("SHUFFLE"))
	anim.enqueue(_ev("SHUFFLE"))
	assert_eq(sfx.played.size(), 1)
	anim.advance(0.2)
	assert_eq(sfx.played.size(), 1)
	anim.advance(0.2)
	assert_eq(sfx.played.size(), 2)
	assert_eq(drained[0], 0)
	anim.advance(0.5)
	assert_eq(drained[0], 1)
	assert_eq(anim.pending, 0)


func test_prompt_flushes_long_queue_within_1_5s() -> void:
	for i in 20:
		anim.enqueue(_ev("SPELL_CAST", {"cardId": i, "cardName": "X", "playerIndex": "0"}))
	assert_gt(anim.remaining_seconds(), 1.5)
	var before := sfx.played.size()
	anim.on_prompt(PendingAction.new(), true)
	assert_lte(anim.remaining_seconds(), 1.5)
	assert_eq(anim.pending, 0)
	# Al massimo un suono in più, quello dell'ultimo evento.
	assert_lte(sfx.played.size() - before, 1)


func test_prompt_keeps_short_queue_or_when_cannot_act() -> void:
	for i in 3:
		anim.enqueue(_ev("SHUFFLE"))
	anim.on_prompt(PendingAction.new(), true)
	assert_eq(anim.pending, 3)
	for i in 20:
		anim.enqueue(_ev("SHUFFLE"))
	anim.on_prompt(PendingAction.new(), false)
	anim.on_prompt(null, true)
	assert_eq(anim.pending, 23)


func test_effects_on_table_do_not_crash_on_replay() -> void:
	var table: Table = load("res://scenes/game/table.tscn").instantiate()
	add_child_autofree(table)
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file("res://tests/fixtures/replay_pauper_1.esreplay"))
	table.set_feed(feed)
	var an := table.event_animator()
	assert_not_null(an)
	for i in 400:
		feed.step(1)
	assert_gt(an.pending + an.tweens_created, 0)
