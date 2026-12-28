extends GutTest
## Animazioni del mockup a7: ognuna parte dal suo evento nella coda dell'EventAnimator, con il
## suo suono, e non ritarda mai una decisione oltre 1,5 s. Tappare e stappare partono dallo stato.

class FakeSfx:
	extends Node
	var played: Array = []
	func play(id: String) -> void:
		played.append(id)


class FakeSettings:
	extends Node
	var effects := "full"
	func get_value(section: String, key: String) -> Variant:
		if section == "visuals" and key == "animation_speed":
			return 1.0
		if section == "visuals" and key == "effects":
			return effects
		return null


class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var back: Texture2D = CardCatalog._make_tex(Color.BLUE, Color.WHITE)
	var normal: Texture2D = CardCatalog._make_tex(Color.YELLOW, Color.WHITE)
	func texture(n: String, _s: String = "normal") -> Texture2D:
		return normal if n != "" else ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return back
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


class FakeFeed:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		state_changed.emit(state)


var sfx: FakeSfx
var settings: FakeSettings
var cat: FakeCatalog


func before_each() -> void:
	sfx = FakeSfx.new()
	settings = FakeSettings.new()
	cat = FakeCatalog.new()
	for n in [sfx, settings, cat]:
		add_child_autofree(n)


func _ev(type: String, extra := {}) -> Dictionary:
	var d := {"type": type, "sequenceNumber": 1, "message": ""}
	d.merge(extra, true)
	return d


func _events() -> Dictionary:
	return {
		"cast": _ev("SPELL_CAST", {"cardId": 60, "cardName": "Bear", "playerIndex": "1"}),
		"attack": _ev("ATTACKERS_DECLARED", {"attackerIds": [10], "amount": 1, "playerIndex": "1"}),
		"card_damage": _ev("CARD_DAMAGED", {"targetCardId": 10, "amount": 3}),
		"player_damage": _ev("PLAYER_DAMAGED", {"playerIndex": "0", "amount": 5}),
		"draw": _ev("CARD_ZONE_CHANGE", {"fromZone": "Library", "toZone": "Hand", "zoneOwnerIndex": "1"}),
		"death": _ev("CARD_ZONE_CHANGE", {"cardId": 10, "cardName": "Bear", "fromZone": "Battlefield",
			"toZone": "Graveyard", "zoneOwnerIndex": "1"}),
	}


func _animator() -> EventAnimator:
	var an := EventAnimator.new()
	an.sfx = sfx
	an.settings = settings
	an.auto_process = false
	add_child_autofree(an)
	return an


func test_each_animation_is_queued_with_its_sound() -> void:
	var sounds := {"cast": "cast", "attack": "attack", "card_damage": "damage",
		"player_damage": "damage", "draw": "draw", "death": "die"}
	var evs := _events()
	for k in evs:
		var an := _animator()
		an.enqueue(evs[k])
		assert_eq(an.pending, 1, "%s in coda" % k)
		assert_gt(an.remaining_seconds(), 0.0, "%s ha una durata" % k)
		assert_eq(sfx.played[-1], sounds[k], "suono di %s" % k)
	assert_false(_animator()._animates(_ev("CARD_ZONE_CHANGE", {"fromZone": "Hand", "toZone": "Stack"})))


func test_animations_never_delay_a_decision_beyond_1_5_s() -> void:
	var an := _animator()
	for k in _events():
		assert_lte(an.duration_for(_events()[k]), EventAnimator.FLUSH_LIMIT, "%s più corta di 1,5 s" % k)
	for i in 4:
		for k in _events():
			an.enqueue(_events()[k])
	assert_gt(an.remaining_seconds(), EventAnimator.FLUSH_LIMIT)
	an.on_prompt(PendingAction.new(), true)
	assert_lte(an.remaining_seconds(), EventAnimator.FLUSH_LIMIT)
	assert_eq(an.pending, 0)


# --- con il tavolo vero (1600×900) ------------------------------------------------------------

func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false, "zone": "Battlefield",
		"power": 2, "toughness": 2}
	d.merge(extra, true)
	return d


func _state(bf: Array, hand: Array) -> Dictionary:
	var players: Array = []
	for i in 2:
		players.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40,
			"handSize": hand.size() if i == 1 else 0, "hand": hand if i == 1 else [],
			"battlefield": bf if i == 1 else [], "graveyard": [], "exile": []})
	return {"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"players": players, "stack": [], "pendingAction": null}


func _table(bf: Array, hand: Array) -> Array:
	var vp := SubViewport.new()
	vp.size = Vector2i(1600, 900)
	add_child_autofree(vp)
	var t: Table = load("res://scenes/game/table.tscn").instantiate()
	t.catalog = cat
	vp.add_child(t)
	var an := t.event_animator()
	an.sfx = sfx
	an.settings = settings
	an.auto_process = false
	an.set_process(false)
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	t.set_feed(feed)
	feed.push(_state(bf, hand))
	await get_tree().process_frame
	return [t, an, feed]


func _fx(t: Table) -> Array:
	var out: Array = []
	for c in t.overlay_layer().get_children():
		if c is Control and c.name != "OverlayRoot" and not c.is_queued_for_deletion():
			out.append(c)
	return out


func test_cast_grows_at_center_with_golden_glow() -> void:
	var r: Array = await _table([], [_card(60, "Bear", {"zone": "Hand"})])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var hand_pos := t.view_for(60).global_center()
	an.enqueue(_events()["cast"])
	var g: Control = _fx(t)[0]
	assert_eq((g.get_node("Art") as TextureRect).texture, cat.normal, "l'immagine della carta")
	assert_not_null(g.get_node_or_null("Glow"), "bagliore dorato")
	assert_almost_eq(g.position + g.size / 2.0, hand_pos, Vector2(1, 1), "parte dalla carta in mano")
	await wait_seconds(0.3)
	assert_gt(g.scale.x, 1.2, "si ingrandisce al centro")
	var center := t.get_global_rect().get_center()
	assert_lt((g.position + g.size / 2.0).distance_to(center), 120.0)
	an.flush()


func test_damage_shakes_flashes_and_floats_number() -> void:
	var r: Array = await _table([_card(10, "Bear")], [])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var v := t.view_for(10)
	an.enqueue(_events()["card_damage"])
	var labels := _fx(t).filter(func(c: Control) -> bool: return c is Label)
	assert_eq(labels.size(), 1)
	assert_eq((labels[0] as Label).text, "\u22123")
	assert_ne(v.modulate, Color.WHITE, "lampo rosso")
	await wait_seconds(0.04)
	assert_true(v.fx_offset != Vector2.ZERO or v.fx_rotation != 0.0, "scossa")
	an.flush()
	assert_eq(v.fx_offset, Vector2.ZERO)
	assert_eq(v.fx_rotation, 0.0)
	assert_eq(v.modulate, Color.WHITE)


func test_death_ghost_survives_the_state_that_removes_the_card() -> void:
	var r: Array = await _table([_card(10, "Bear"), _card(11, "Elf")], [])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var feed: FakeFeed = r[2]
	var where := t.view_for(10).global_center()
	an.enqueue(_ev("SHUFFLE")) # in corso: la morte aspetta in coda
	an.enqueue(_events()["death"])
	feed.push(_state([_card(11, "Elf")], [])) # lo stato toglie la carta prima dell'effetto
	await get_tree().process_frame
	assert_null(t.view_for(10))
	an.advance(EventAnimator.BASE_DURATION + 0.01)
	var g: Control = _fx(t)[0]
	assert_almost_eq(g.position + g.size / 2.0, where, Vector2(1, 1), "parte da dove era la carta")
	await wait_seconds(0.25)
	var mat := (g.get_node("Art") as TextureRect).material as ShaderMaterial
	assert_gt(float(mat.get_shader_parameter("gray")), 0.3, "diventa grigia")
	assert_ne(g.rotation_degrees, 0.0, "si inclina")
	var shared: Variant = CardView.rounded_material().get_shader_parameter("gray")
	assert_true(shared == null or float(shared) == 0.0, "il materiale condiviso delle carte non cambia")
	an.flush()


func test_draw_flips_to_the_new_card_in_your_hand() -> void:
	var r: Array = await _table([], [_card(60, "Bear", {"zone": "Hand"})])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var feed: FakeFeed = r[2]
	an.enqueue(_events()["draw"])
	var g: Control = _fx(t)[0]
	var art: TextureRect = g.get_node("Art")
	assert_eq(art.texture, cat.back, "parte coperta dal grimorio")
	assert_lt(g.scale.x, 0.6)
	feed.push(_state([], [_card(60, "Bear", {"zone": "Hand"}), _card(61, "Elf", {"zone": "Hand"})]))
	await wait_seconds(0.3)
	assert_eq(art.texture, cat.normal, "si gira sulla carta pescata")
	an.flush()


func test_tap_and_untap_rotate_with_one_sound() -> void:
	var lands := [_card(1, "Forest", {"types": ["Land"]}), _card(2, "Forest", {"types": ["Land"]}),
		_card(3, "Forest", {"types": ["Land"]})]
	var r: Array = await _table(lands, [])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var feed: FakeFeed = r[2]
	var before := an.tweens_created
	var tapped: Array = []
	for d in lands:
		var x: Dictionary = d.duplicate()
		x["tapped"] = true
		tapped.append(x)
	feed.push(_state(tapped, []))
	assert_eq(an.tweens_created - before, 3, "una rotazione per terra")
	assert_eq(sfx.played.count("tap"), 1, "un solo suono")
	var v := t.view_for(1)
	await wait_seconds(0.08)
	assert_gt(v.rotation_degrees, 0.0)
	await wait_seconds(0.3)
	assert_almost_eq(v.rotation_degrees, 90.0, 0.01)
	settings.effects = "off"
	an._last_tap_sound = -100000
	before = an.tweens_created
	feed.push(_state(lands, []))
	assert_eq(an.tweens_created, before, "effetti spenti: nessuna animazione")
	assert_eq(v.rotation_degrees, 0.0)
	assert_eq(sfx.played.count("tap"), 2, "il suono resta")


func test_new_cards_do_not_animate_tap() -> void:
	var r: Array = await _table([], [])
	var an: EventAnimator = r[1]
	var feed: FakeFeed = r[2]
	feed.push(_state([_card(1, "Forest", {"types": ["Land"], "tapped": true})], []))
	assert_eq(an.tweens_created, 0, "entra tappata: niente rotazione")


func test_attack_moves_forward_and_leans() -> void:
	var r: Array = await _table([_card(10, "Bear")], [])
	var t: Table = r[0]
	var an: EventAnimator = r[1]
	var feed: FakeFeed = r[2]
	var v := t.view_for(10)
	var rest := v.position
	an.enqueue(_events()["attack"])
	feed.push(_state([_card(10, "Bear", {"isAttacking": true, "tapped": true})], []))
	await wait_seconds(0.06)
	assert_lt(v.position.y, rest.y, "avanza verso l'avversario")
	assert_lt(v.fx_rotation, 0.0, "si sporge in avanti")
	await wait_seconds(0.4)
	assert_eq(v.highlight, "attacking", "bordo rosso")
	an.flush()
	assert_eq(v.fx_rotation, 0.0)


func test_playable_rim_breathes() -> void:
	var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
	v.catalog = cat
	add_child_autofree(v)
	v.bind(Card.from_dict(_card(1, "Bear")))
	v.highlight = "playable"
	assert_true(v.is_processing())
	var b0 := v.breath()
	await wait_seconds(0.3)
	assert_gt(v.breath(), b0, "il bordo verde respira")
	v.highlight = ""
	await get_tree().process_frame
	assert_false(v.is_processing())
