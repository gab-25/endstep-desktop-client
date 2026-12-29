extends GutTest

const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"


class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var back: Texture2D = CardCatalog._make_tex(Color.BLUE, Color.WHITE)
	var requested: Array = []
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return back
	func info(_n: String) -> Dictionary:
		return {}
	func request(names: Array) -> void:
		requested.append_array(names)


## Feed sintetico: lo stato si imposta a mano.
class FakeFeed:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		state_changed.emit(state)
		prompt = state.pending_action
		prompt_changed.emit(prompt)


var cat: FakeCatalog
var table: Table


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)
	table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	add_child_autofree(table)


func _replay() -> ReplayFeed:
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))
	table.set_feed(feed)
	return feed


func _goto(feed: ReplayFeed, frame: int) -> void:
	while feed.current_position()["frame_index"] < frame:
		var before: int = feed.current_position()["frame_index"]
		feed.step(1)
		if feed.current_position()["frame_index"] == before:
			break


func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false}
	d.merge(extra, true)
	return d


func _state(bf0: Array, bf1: Array, hand1: Array = [], pending: Variant = null) -> Dictionary:
	return {
		"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"players": [
			{"id": "0", "name": "Opponent", "life": 20, "librarySize": 40, "handSize": 2,
				"hand": [{"id": 900, "name": "Hidden card", "faceDown": true},
					{"id": 901, "name": "Hidden card", "faceDown": true}],
				"battlefield": bf0, "graveyard": [], "exile": []},
			{"id": "1", "name": "Io", "life": 18, "librarySize": 41, "handSize": hand1.size(),
				"hand": hand1, "battlefield": bf1, "graveyard": [_card(50, "Lightning Bolt")],
				"exile": []},
		],
		"stack": [], "pendingAction": pending,
	}


func test_initial_state_zones() -> void:
	var feed := _replay()
	# Frame 113: mulligan finiti (Player B tiene 5 carte, Player A 7), turno 1 non ancora
	# iniziato. È l'ultimo stato in cui l'avversario ha ancora 7 carte coperte in mano.
	_goto(feed, 113)
	assert_eq(table.bottom_seat(), 1, "il giocatore locale in basso")
	assert_eq(table.top_seat(), 0)
	assert_eq(table.player_count(), 2)
	var opp := table.hand_views(0)
	assert_eq(opp.size(), 7, "7 dorsi nella mano avversaria")
	for v: CardView in opp:
		assert_true(v.card.is_hidden())
		assert_eq(v._art.texture, cat.back)
	assert_eq(table.hand_views(1).size(), feed.state.players[1].hand.size())
	assert_eq(table.opponent_hand_count_text(), "×7")
	assert_eq(table.life_text(0), "20")
	assert_eq(table.life_text(1), "20")
	assert_gt(cat.requested.size(), 0, "nomi delle carte richiesti al catalogo")
	assert_false(cat.requested.has("Hidden card"))


func test_update_reuses_card_nodes() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	var land := _card(1, "Forest", {"types": ["Land"]})
	feed.push(_state([], [land, _card(2, "Elvish Mystic"), _card(3, "Quirion Ranger")]))
	var v1 := table.view_for(1)
	var v2 := table.view_for(2)
	var v3 := table.view_for(3)
	assert_not_null(v1)
	assert_true(table.land_views(1).has(v1), "terra nella fila delle terre")
	assert_true(table.front_views(1).has(v2), "creatura nella fila davanti")
	feed.push(_state([], [land, _card(3, "Quirion Ranger", {"tapped": true}), _card(4, "Llanowar Elves")]))
	assert_same(table.view_for(1), v1, "stesso id, stesso nodo")
	assert_same(table.view_for(3), v3)
	assert_true(v3.tapped, "nodo riusato con i dati nuovi")
	assert_null(table.view_for(2))
	assert_true(not is_instance_valid(v2) or v2.is_queued_for_deletion(), "carta sparita liberata")
	assert_not_null(table.view_for(4))
	# Dalla mano al campo: stesso nodo.
	feed.push(_state([], [land], [_card(7, "Forest", {"types": ["Land"]})]))
	var v7 := table.view_for(7)
	assert_true(table.hand_views(1).has(v7))
	feed.push(_state([], [land, _card(7, "Forest", {"types": ["Land"]})]))
	assert_same(table.view_for(7), v7)
	assert_true(table.land_views(1).has(v7))


func test_playable_highlight_from_prompt() -> void:
	var feed := _replay()
	_goto(feed, 125)
	assert_eq(feed.prompt.type, "PRIORITY")
	var ids := {}
	for o in feed.prompt.raw["cardOptions"]:
		ids[int(o["id"])] = true
	var lit := 0
	for v: CardView in table.hand_views(1):
		if ids.has(v.card.id):
			assert_eq(v.highlight, "playable", v.card.name)
			lit += 1
		else:
			assert_eq(v.highlight, "", v.card.name)
	assert_gt(lit, 0)
	_goto(feed, 130) # PAY_MANA: niente evidenziazione
	assert_ne(feed.prompt.type, "PRIORITY")
	for v: CardView in table.hand_views(1):
		assert_eq(v.highlight, "")


func test_stack_shows_items() -> void:
	var feed := _replay()
	_goto(feed, 840)
	var items := table.stack_panel().items()
	assert_eq(items.size(), 2)
	assert_eq(items[0]["name"], "Snuff Out", "in cima ciò che risolve per primo")
	assert_eq(items[1]["name"], "Nyxborn Hydra")
	assert_eq(items[0]["controller"], "Player A")
	assert_eq(items[1]["controller"], "you")
	assert_eq(table.stack_panel().row_count(), 2)


func test_phase_ladder_maps_steps() -> void:
	assert_eq(PhaseLadder.LABELS.size(), 13)
	assert_eq(PhaseLadder.step_index("UNTAP", "UNTAP"), 0)
	assert_eq(PhaseLadder.step_index("MAIN1", "MAIN1"), 3)
	assert_eq(PhaseLadder.step_index("BEGIN_COMBAT", "COMBAT_BEGIN"), 4)
	assert_eq(PhaseLadder.step_index("DECLARE_ATTACKERS", "COMBAT_DECLARE_ATTACKERS"), 5)
	assert_eq(PhaseLadder.step_index("DECLARE_BLOCKERS", "COMBAT_DECLARE_BLOCKERS"), 6)
	assert_eq(PhaseLadder.step_index("COMBAT_DAMAGE", "COMBAT_DAMAGE"), 8)
	assert_eq(PhaseLadder.step_index("END_COMBAT", "COMBAT_END"), 9)
	assert_eq(PhaseLadder.step_index("MAIN2", "MAIN2"), 10)
	assert_eq(PhaseLadder.step_index("END_STEP", "END_OF_TURN"), 11)
	assert_eq(PhaseLadder.step_index("CLEANUP", "CLEANUP"), 12)
	assert_eq(PhaseLadder.step_index("FIRST_STRIKE_DAMAGE", "COMBAT_FIRST_STRIKE_DAMAGE"), 7, "1st Strike")
	assert_eq(PhaseLadder.step_index("UNKNOWN", "UNKNOWN"), -1)
	var feed := _replay()
	_goto(feed, 545)
	assert_eq(table.phase_ladder().current, 6, "una sola scala, sui bloccanti")


func test_game_log_keeps_last_200() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	table.set_feed(feed)
	for i in 230:
		feed.event_received.emit({"type": "ADD_LOG", "message": "riga %d" % i})
	feed.event_received.emit({"type": "TURN_PHASE"}) # senza message: ignorato
	var lines := table.game_log().lines()
	assert_eq(lines.size(), 200)
	assert_eq(lines[0], "riga 30")
	assert_eq(lines[199], "riga 229")


func test_zone_buttons_open_list() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	feed.push(_state([], []))
	table.open_zone(1, "graveyard")
	var popup := table.zone_popup()
	assert_true(popup.visible)
	assert_eq(popup.entries(), ["Lightning Bolt"])
	table.open_zone(0, "library")
	assert_eq(popup.entries(), [], "il grimorio è coperto: solo il numero")


func test_spectator_seat_zero_at_bottom() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = -1
	table.set_feed(feed)
	feed.push(_state([], []))
	assert_eq(table.bottom_seat(), 0)
	assert_eq(table.top_seat(), 1)


func test_anchors_and_click_signal() -> void:
	assert_true(table.decision_anchor() is Control)
	assert_true(table.overlay_layer() is CanvasLayer)
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	feed.push(_state([], [_card(2, "Elvish Mystic")]))
	watch_signals(table)
	table.view_for(2).clicked.emit(2, MOUSE_BUTTON_LEFT)
	assert_signal_emitted_with_parameters(table, "card_clicked", [2, MOUSE_BUTTON_LEFT])


func test_hand_fan_rotation_survives_texture_ready() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	var hand := [_card(7, "Forest", {"types": ["Land"]}), _card(8, "Duress"), _card(9, "Ponder")]
	feed.push(_state([], [], hand))
	var v := table.view_for(7)
	var rot := v.rotation_degrees
	assert_ne(rot, 0.0, "la prima carta del ventaglio è inclinata")
	cat.texture_ready.emit("Forest", "normal")
	assert_eq(v.rotation_degrees, rot, "l'immagine arrivata non raddrizza la carta")


func test_top_seat_with_local_seat_beyond_one() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 2
	table.set_feed(feed)
	var d := _state([], [])
	var third: Dictionary = (d["players"][1] as Dictionary).duplicate(true)
	third["id"] = "2"
	third["name"] = "Terzo"
	d["players"].append(third)
	feed.push(d)
	assert_eq(table.bottom_seat(), 2)
	assert_eq(table.top_seat(), 0, "in alto il primo posto diverso da quello locale")


func test_hand_cards_have_no_inner_hover_zoom() -> void:
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	feed.push(_state([], [_card(2, "Elvish Mystic")], [_card(8, "Duress")]))
	var hv := table.view_for(8)
	assert_false(hv.hover_zoom, "nella mano ingrandisce solo HandFan")
	assert_true(table.view_for(2).hover_zoom, "sul campo resta l'hover di CardView")
	hv._on_mouse_entered()
	await wait_physics_frames(20)
	assert_eq(hv._visual.scale, Vector2.ONE)
	assert_almost_eq(hv.scale.x, (table._hands["bottom"] as HandFan)._base[hv]["scale"] * HandFan.HOVER_SCALE, 0.001)


## I test di geometria vogliono un tavolo 1600×900 (il viewport headless è minuscolo).
func _sized() -> void:
	table.set_anchors_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1600, 900)


func test_phase_ladder_sits_bottom_right() -> void:
	_sized()
	var feed := _replay()
	_goto(feed, 113)
	await wait_physics_frames(2)
	var t := table.get_global_rect()
	var r := table.phase_ladder().get_global_rect()
	r.position -= t.position
	assert_true(table.phase_ladder().visible)
	assert_gt(r.position.x, 1100.0, "in basso a destra")
	assert_gt(r.position.y, 650.0, "in basso a destra")
	assert_lte(r.end.x, 1600.0)
	assert_lte(r.end.y, 900.0)


func test_log_toggle_sits_under_stack() -> void:
	_sized()
	var feed := _replay()
	_goto(feed, 840)
	await wait_physics_frames(2)
	var stack_rect := table.stack_panel().get_global_rect()
	var log_rect := table.game_log().get_global_rect()
	assert_gt(log_rect.position.y, stack_rect.end.y - 1.0)
	assert_lt(log_rect.position.y - stack_rect.end.y, 20.0, "il registro è subito sotto la pila")


func test_opponent_backs_are_small_and_spread() -> void:
	_sized()
	var feed := _replay()
	_goto(feed, 113)
	await wait_physics_frames(2)
	var backs := table.hand_views(0)
	assert_eq(backs.size(), 7)
	var w := CardView.DEFAULT_SIZE.x * backs[0].scale.x
	assert_almost_eq(w, 38.0, 4.0, "dorsi larghi circa 38 px")
	for i in range(1, backs.size()):
		assert_gt(backs[i].position.x - backs[i - 1].position.x, w * 0.5, "dorsi in gran parte visibili")
		assert_eq(backs[i].rotation_degrees, 0.0)


## In 1 contro 1 la freccia d'attacco finisce sul ritratto dell'avversario (con il margine
## ARROW_GAP), non sulle chip di grimorio, cimitero ed esilio sotto la vita.
func test_attack_arrow_ends_at_opponent_portrait_1v1() -> void:
	_sized()
	var feed := FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	table.set_feed(feed)
	feed.push(_state([], [_card(10, "Bear")]))
	await wait_physics_frames(2)
	var hud: Dictionary = table._huds["top"]
	var portrait := (hud["avatar"] as Control).get_global_rect().grow(Table.ARROW_GAP + 0.5)
	var o := table.get_global_rect().position
	for from: Vector2 in [o + Vector2(800, 600), o + Vector2(300, 500), o + Vector2(1200, 300),
			o + Vector2(60, 700)]:
		var p := table.arrow_point(0, from)
		assert_true(portrait.has_point(p), "sul ritratto da %s: %s / %s" % [from, p, portrait])
		for z in ["library", "graveyard", "exile"]:
			var chip := (hud[z] as Control).get_global_rect()
			assert_false(chip.has_point(p), "fuori dalla chip %s da %s: %s / %s" % [z, from, p, chip])
