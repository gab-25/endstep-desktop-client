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
		"life_loss", "life_gain", "counter", "shuffle", "reveal", "turn_start"])


class FakeFeedLocal:
	extends GameFeed


func test_game_outcome_sounds() -> void:
	var t := Table.new()
	var f := FakeFeedLocal.new()
	t.feed = f
	add_child_autofree(t)
	anim.attach_table(t)
	var win := _ev("GAME_OUTCOME", {"playerIndex": "1", "message": "Winner: Player B"})
	f.local_seat = -1
	assert_eq(anim.sound_for(win), "")
	f.local_seat = 1
	assert_eq(anim.sound_for(win), "win")
	f.local_seat = 0
	assert_eq(anim.sound_for(win), "lose")


func test_queue_cap_plays_only_newest_dropped_sound() -> void:
	anim.enqueue(_ev("SHUFFLE")) # in corso
	var before := sfx.played.size()
	for i in EventAnimator.MAX_PENDING - 1:
		anim.enqueue(_ev("SHUFFLE"))
	assert_eq(sfx.played.size(), before)
	anim.enqueue(_ev("LAND_PLAYED", {"cardId": 1}))
	anim.enqueue(_ev("SPELL_CAST", {"cardId": 1, "playerIndex": "0"}))
	assert_eq(anim._queue.size(), EventAnimator.MAX_PENDING)
	assert_eq(sfx.played.size() - before, 1)
	assert_eq(sfx.played[-1], "shuffle")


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


# --- con un Table vero ----------------------------------------------------------------------

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


func _real_table(effects: String) -> Array:
	var cat := FakeCatalog.new()
	add_child_autofree(cat)
	settings.effects = effects
	var table: Table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	add_child(table)
	var an := table.event_animator()
	an.sfx = sfx
	an.settings = settings
	an.auto_process = false
	an.set_process(false)
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file("res://tests/fixtures/replay_pauper_1.esreplay"))
	table.set_feed(feed)
	return [table, an, feed]


func _step_until_attack(feed: ReplayFeed) -> bool:
	var seen := [false]
	feed.event_received.connect(func(ev: Dictionary) -> void:
		if ev.get("type") == "ATTACKERS_DECLARED" and not (ev.get("attackerIds", []) as Array).is_empty():
			seen[0] = true)
	for i in 3000:
		if seen[0]:
			return true
		feed.step(1)
	return seen[0]


func _overlay_fx_count(table: Table) -> int:
	var n := 0
	for c in table.overlay_layer().get_children():
		if c is Control and c.name != "OverlayRoot":
			n += 1
	return n


func test_table_full_effects_create_tweens() -> void:
	var r := _real_table("full")
	var table: Table = r[0]
	var an: EventAnimator = r[1]
	assert_true(_step_until_attack(r[2]))
	assert_gt(an.tweens_created, 0)
	assert_gt(sfx.played.size(), 0)
	table.free()


func test_table_effects_off_no_tweens_but_sounds() -> void:
	var r := _real_table("off")
	var table: Table = r[0]
	var an: EventAnimator = r[1]
	assert_true(_step_until_attack(r[2]))
	assert_eq(an.tweens_created, 0)
	assert_gt(sfx.played.size(), 0)
	table.free()


func test_table_flush_removes_nodes_and_restores_modulate() -> void:
	var r := _real_table("full")
	var table: Table = r[0]
	var an: EventAnimator = r[1]
	assert_true(_step_until_attack(r[2]))
	an.advance(0.05)
	assert_gt(_overlay_fx_count(table), 0)
	an.flush()
	await get_tree().process_frame
	assert_eq(_overlay_fx_count(table), 0)
	for seat in [table.bottom_seat(), table.top_seat()]:
		assert_eq(table.life_label(seat).modulate, Color.WHITE)
		for v in table.front_views(seat) + table.land_views(seat):
			assert_eq(v.modulate, Color.WHITE)
	table.free()


func test_table_new_state_during_effect_and_free_mid_effect() -> void:
	var r := _real_table("full")
	var table: Table = r[0]
	var an: EventAnimator = r[1]
	var feed: ReplayFeed = r[2]
	assert_true(_step_until_attack(feed))
	feed.step(5) # nuovi stati mentre l'effetto è in corso
	an.advance(0.1)
	await get_tree().process_frame
	table.free() # liberato a metà effetto
	await get_tree().process_frame
	assert_true(true)
