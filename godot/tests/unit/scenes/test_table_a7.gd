extends GutTest
## Tavolo del mockup a7: terre uguali impilate con il numero (le tappate a parte), creature più
## grandi, mano di Arena a 1600×900 senza anteprima doppia.

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var normal: Texture2D = CardCatalog._make_tex(Color.YELLOW, Color.WHITE)
	var ready_normal: Dictionary = {}
	func texture(n: String, _s: String = "normal") -> Texture2D:
		return normal if ready_normal.has(n) else ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


class FakeFeed:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		state_changed.emit(state)
		prompt = state.pending_action
		prompt_changed.emit(prompt)


var cat: FakeCatalog


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)


func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false, "zone": "Battlefield"}
	d.merge(extra, true)
	return d


func _land(id: int, name: String, tapped := false, extra := {}) -> Dictionary:
	var d := _card(id, name, {"types": ["Land"], "tapped": tapped})
	d.merge(extra, true)
	return d


func _view(d: Dictionary) -> CardView:
	var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
	v.catalog = cat
	add_child_autofree(v)
	v.bind(Card.from_dict(d))
	return v


func _area(cards: Array) -> PlayerArea:
	var area := PlayerArea.new()
	area.size = Vector2(920, 330)
	add_child_autofree(area)
	var views: Array = []
	for d in cards:
		views.append(_view(d))
	area.set_cards(views)
	return area


# --- pile di terre ----------------------------------------------------------------------------

func test_identical_untapped_lands_stack_with_count() -> void:
	var area := _area([_land(1, "Forest"), _land(2, "Swamp"), _land(3, "Forest"), _land(4, "Forest"),
		_land(5, "Forest")])
	var g := area.land_groups()
	assert_eq(g.size(), 2)
	assert_eq(g[0]["name"], "Forest")
	assert_eq(g[0]["count"], 4)
	assert_eq(g[0]["ids"], [1, 3, 4, 5])
	assert_eq(g[1]["name"], "Swamp")
	assert_eq(g[1]["count"], 1)
	assert_eq(area.badge_texts(), ["×4"], "numero solo sulle pile di più carte")
	assert_eq(area.lands().size(), 5, "ogni terra resta una carta a sé")
	# La cima è l'ultima disegnata e sfalsata in basso a destra.
	var views := area.lands()
	var top: CardView = views.filter(func(v: CardView) -> bool: return v.card.id == 5)[0]
	var bottom: CardView = views.filter(func(v: CardView) -> bool: return v.card.id == 1)[0]
	assert_gt(top.get_index(), bottom.get_index())
	assert_gt(top.position.x, bottom.position.x)
	assert_gt(top.position.y, bottom.position.y)
	assert_eq(area.pile_top(1), top)


func test_tapped_lands_split_into_their_own_rotated_pile() -> void:
	var area := _area([_land(1, "Forest", true), _land(2, "Forest"), _land(3, "Forest"),
		_land(4, "Forest", true), _land(5, "Forest")])
	var g := area.land_groups()
	assert_eq(g.size(), 2)
	assert_eq([g[0]["tapped"], g[0]["count"]], [false, 3], "prima le stappate")
	assert_eq([g[1]["tapped"], g[1]["count"]], [true, 2])
	assert_eq(area.badge_texts(), ["×3", "×2"])
	for v in area.lands():
		assert_eq(v.rotation_degrees, 90.0 if v.tapped else 0.0)
	# La pila tappata sta accanto, non sopra quella stappata.
	var untapped_right := 0.0
	var tapped_left := INF
	for v in area.lands():
		var b := v.get_global_rect() if not v.tapped else v.global_bounds()
		if v.tapped:
			tapped_left = minf(tapped_left, b.position.x)
		else:
			untapped_right = maxf(untapped_right, v.global_bounds().end.x)
	assert_gt(tapped_left, untapped_right)


func test_lands_with_counters_attachments_or_highlight_stay_apart() -> void:
	var area := _area([_land(1, "Forest"), _land(2, "Forest", false, {"counters": {"Level": 1}}),
		_land(3, "Forest"), _land(4, "Forest"),
		_card(9, "Utopia Sprawl", {"types": ["Enchantment"], "zone": "Battlefield"}),
		_land(5, "Forest", false, {"attachedCards": [{"id": 9}]})])
	var counts: Array = area.land_groups().map(func(x: Dictionary) -> int: return x["count"])
	assert_eq(counts, [3, 1, 1])
	assert_eq(area.attachments_of(5).size(), 1, "l'incanto resta sotto la sua terra")
	# Una terra scelta (evidenziata) esce dalla pila.
	for v in area.lands():
		if v.card.id == 3:
			v.highlight = "selected"
	area.relayout()
	counts = area.land_groups().map(func(x: Dictionary) -> int: return x["count"])
	assert_eq(counts, [2, 1, 1, 1])


func test_pile_counts_cascade_at_most_four_steps() -> void:
	var lands: Array = []
	for i in 9:
		lands.append(_land(i + 1, "Island"))
	var area := _area(lands)
	assert_eq(area.badge_texts(), ["×9"])
	var xs := {}
	for v in area.lands():
		xs[snappedf(v.position.x, 0.1)] = true
	assert_eq(xs.size(), 5, "cinque posizioni: le altre stanno sotto la prima")


func test_creatures_bigger_than_lands() -> void:
	var area := _area([_land(1, "Forest"), _land(2, "Forest"), _card(10, "Bear"), _card(11, "Elf")])
	var land_h := area.lands()[0].scale.y * CardView.DEFAULT_SIZE.y
	var front_h := area.front()[0].scale.y * CardView.DEFAULT_SIZE.y
	assert_almost_eq(front_h, 330.0 * PlayerArea.FRONT_HEIGHT, 0.5, "creature al 56% dell'area")
	assert_almost_eq(land_h, 330.0 * PlayerArea.LAND_HEIGHT, 0.5)
	assert_gt(front_h, 330.0 * 0.48 + 20.0, "più grandi di prima (48%)")
	# Le file non si sovrappongono: davanti verso il centro (in alto per te), terre dietro.
	var f := area.front()[0].get_global_rect()
	var l := area.lands()[0].get_global_rect()
	assert_lte(f.end.y, l.position.y + 1.0)


# --- sul tavolo -------------------------------------------------------------------------------

func _viewport() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(1600, 900)
	add_child_autofree(vp)
	return vp


func _table_with(bf: Array, hand: Array, n_players := 2) -> Array:
	var t: Table = load("res://scenes/game/table.tscn").instantiate()
	t.catalog = cat
	_viewport().add_child(t)
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	t.set_feed(feed)
	feed.push(_state(bf, hand, n_players))
	await get_tree().process_frame
	await get_tree().process_frame
	return [t, feed]


func _state(bf: Array, hand: Array, n_players := 2, stack := []) -> Dictionary:
	var players: Array = []
	for i in n_players:
		players.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40,
			"handSize": hand.size() if i == 1 else 0, "hand": hand if i == 1 else [],
			"battlefield": bf if i == 1 else [], "graveyard": [], "exile": []})
	return {"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"players": players, "stack": stack, "pendingAction": null}


func test_click_on_pile_reaches_top_card_and_targets_are_per_card() -> void:
	var r: Array = await _table_with([_land(1, "Forest"), _land(2, "Forest"), _land(3, "Forest")], [])
	var t: Table = r[0]
	var top := t.view_for(3)
	assert_eq(t.land_views(1).size(), 3)
	assert_eq(t.card_at(top.global_center()), 3, "il clic sulla pila arriva alla cima")
	t.set_decision_highlights({1: "target", 2: "target", 3: "target"})
	assert_eq(t._areas["bottom"].badge_texts(), ["×3"], "stessa evidenziazione: stessa pila")
	t.set_decision_highlights({1: "target", 2: "target", 3: "selected"})
	assert_eq(t._areas["bottom"].badge_texts(), ["×2"], "la terra scelta esce dalla pila")
	assert_eq(t.view_for(3).highlight, "selected")


func test_hand_cards_150px_and_no_side_preview() -> void:
	cat.ready_normal["Bear"] = true
	var hand: Array = []
	for i in 5:
		hand.append(_card(20 + i, "Bear", {"zone": "Hand"}))
	var r: Array = await _table_with([_card(10, "Bear")], hand)
	var t: Table = r[0]
	var v := t.view_for(22)
	var w := v.size.x * v.get_global_transform().get_scale().x
	assert_almost_eq(w, 150.0, 3.0, "circa 150 px a 1600×900")
	assert_gt(v.global_bounds().end.y, 900.0, "in parte sotto il bordo")
	v.hovered.emit(22, true)
	assert_null(t.preview().card, "la carta sollevata basta: niente anteprima di lato")
	t.view_for(10).hovered.emit(10, true)
	assert_not_null(t.preview().card, "sul campo l'anteprima resta")


func test_hand_stays_left_of_the_decision_bar() -> void:
	var hand: Array = []
	for i in 8:
		hand.append(_card(20 + i, "Forest", {"zone": "Hand", "types": ["Land"]}))
	var r: Array = await _table_with([], hand)
	var t: Table = r[0]
	var bar := PanelContainer.new()
	bar.custom_minimum_size = Vector2(450, 140)
	t.decision_anchor().add_child(bar)
	bar.position = Vector2(0, t.decision_anchor().size.y - 140)
	await get_tree().process_frame
	await get_tree().process_frame
	var right := 0.0
	for v in t.hand_views(1):
		right = maxf(right, v.global_bounds().end.x)
	assert_lt(right, bar.get_global_rect().position.x, "l'ultima carta resta a sinistra della barra")
	bar.free()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(t.hand_fan().max_half, INF, "senza barra il ventaglio torna largo")


func test_highlight_glow_is_soft_and_breathes() -> void:
	var v := _view(_card(1, "Bear"))
	assert_false(v._glow.visible)
	v.highlight = "attacking"
	assert_true(v._glow.visible)
	var sb := v._glow.get_theme_stylebox("panel") as StyleBoxFlat
	assert_eq(sb.shadow_size, 14, "bagliore sfumato di 14 px")
	assert_eq(sb.bg_color.a, 0.0, "nessun riempimento sopra la carta")
	assert_eq(sb.shadow_color, Color(CardView.COLORS["attacking"], 0.55))
	v.highlight = "playable"
	var s0 := sb.shadow_size
	await wait_seconds(0.5)
	assert_gt(sb.shadow_size, s0, "il verde respira")
	v.highlight = ""
	assert_false(v._glow.visible)
