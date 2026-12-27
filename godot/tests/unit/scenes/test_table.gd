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
			{"id": "0", "name": "Avversario", "life": 20, "librarySize": 40, "handSize": 2,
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
	_goto(feed, 113) # dopo i mulligan, prima del turno 1
	assert_eq(table.bottom_seat(), 1, "il giocatore locale in basso")
	assert_eq(table.top_seat(), 0)
	assert_eq(table.player_count(), 2)
	var opp := table.hand_views(0)
	assert_eq(opp.size(), 7, "7 dorsi nella mano avversaria")
	for v: CardView in opp:
		assert_true(v.card.is_hidden())
		assert_eq(v._art.texture, cat.back)
	assert_eq(table.hand_views(1).size(), feed.state.players[1].hand.size())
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
	assert_eq(items[1]["controller"], "tu")
	assert_eq(table.stack_panel().row_count(), 2)


func test_phase_strip_maps_steps() -> void:
	assert_eq(PhaseStrip.LABELS.size(), 12)
	assert_eq(PhaseStrip.step_index("UNTAP", "UNTAP"), 0)
	assert_eq(PhaseStrip.step_index("MAIN1", "MAIN1"), 3)
	assert_eq(PhaseStrip.step_index("BEGIN_COMBAT", "COMBAT_BEGIN"), 4)
	assert_eq(PhaseStrip.step_index("DECLARE_ATTACKERS", "COMBAT_DECLARE_ATTACKERS"), 5)
	assert_eq(PhaseStrip.step_index("DECLARE_BLOCKERS", "COMBAT_DECLARE_BLOCKERS"), 6)
	assert_eq(PhaseStrip.step_index("COMBAT_DAMAGE", "COMBAT_DAMAGE"), 7)
	assert_eq(PhaseStrip.step_index("END_COMBAT", "COMBAT_END"), 8)
	assert_eq(PhaseStrip.step_index("MAIN2", "MAIN2"), 9)
	assert_eq(PhaseStrip.step_index("END_STEP", "END_OF_TURN"), 10)
	assert_eq(PhaseStrip.step_index("CLEANUP", "CLEANUP"), 11)
	assert_eq(PhaseStrip.step_index("UNKNOWN", "UNKNOWN"), -1)
	var feed := _replay()
	_goto(feed, 545)
	assert_eq(table.phase_strip().current, 6)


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
