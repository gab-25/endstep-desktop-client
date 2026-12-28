extends GutTest
## Tavolo a 3 e 4 giocatori. La fixture `game_state_4p.json` è uno stato reale di un tavolo
## Commander privato con 3 bot Forge AI (ospite, turno 4), con i nomi anonimizzati.

const FIXTURE := "res://tests/fixtures/game_state_4p.json"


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


class FakeFeed:
	extends GameFeed
	var sent: Array = []
	func push(d: Dictionary) -> void:
		var old := prompt
		state = GameState.from_dict(d)
		prompt = state.pending_action
		can_act = prompt != null and local_seat >= 0
		state_changed.emit(state)
		if old != prompt:
			prompt_changed.emit(prompt)
	func send_action(a: Dictionary) -> bool:
		if not can_act:
			return false
		sent.append(a)
		can_act = false
		return true


var cat: FakeCatalog
var table: Table
var feed: FakeFeed


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)
	table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	# Dimensione fissa (nei test il genitore non è a tutto schermo).
	table.set_anchors_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1600, 900)
	add_child_autofree(table)
	feed = FakeFeed.new()
	feed.local_seat = 0
	add_child_autofree(feed)
	table.set_feed(feed)


func _fixture() -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	assert_true(d is Dictionary, "fixture leggibile")
	d["pendingAction"] = null
	return d


## Centro di un nodo rispetto al tavolo (nei test il tavolo non parte da 0,0).
func _center(c: Control) -> Vector2:
	return c.get_global_rect().get_center() - table.get_global_rect().position


func _click(c: Control) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = c.size / 2.0
	ev.global_position = c.get_global_rect().get_center()
	c.gui_input.emit(ev)


func test_layout_3_and_4_players() -> void:
	feed.push(_fixture())
	await get_tree().process_frame
	assert_eq(table.player_count(), 4)
	assert_eq(table.bottom_seat(), 0)
	assert_eq(table.opponent_seats(), [1, 2, 3])
	# Dopo di te, in senso orario: sinistra, alto, destra.
	assert_eq(table.panel_slot(1), "left")
	assert_eq(table.panel_slot(2), "top")
	assert_eq(table.panel_slot(3), "right")
	var w := table.size.x
	assert_lt(_center(table.opponent_panel(1)).x, w * 0.3)
	assert_almost_eq(_center(table.opponent_panel(2)).x, w * 0.5, w * 0.05)
	assert_gt(_center(table.opponent_panel(3)).x, w * 0.7)
	assert_lt(_center(table.opponent_panel(2)).y, table.size.y * 0.3)
	assert_eq(table.life_text(2), "40")
	assert_eq(table.land_views(2).size(), 1, "la Forest di Player C nel suo riquadro")
	assert_false(table.top_area_visible(), "a più giocatori niente campo avversario in alto")
	assert_true(table.turn_order_visible())

	# Con 3 giocatori: due riquadri in alto, a sinistra e a destra.
	var d := _fixture()
	(d["players"] as Array).pop_back()
	feed.push(d)
	await get_tree().process_frame
	assert_eq(table.player_count(), 3)
	assert_eq(table.opponent_seats(), [1, 2])
	assert_null(table.opponent_panel(3))
	assert_eq(table.panel_slot(1), "top_left")
	assert_eq(table.panel_slot(2), "top_right")
	assert_lt(_center(table.opponent_panel(1)).x, w * 0.5)
	assert_gt(_center(table.opponent_panel(2)).x, w * 0.5)
	assert_lt(_center(table.opponent_panel(1)).y, table.size.y * 0.3)

	# Tornando a 2 giocatori il tavolo è quello del 1 contro 1.
	(d["players"] as Array).pop_back()
	feed.push(d)
	await get_tree().process_frame
	assert_eq(table.opponent_seats(), [])
	assert_true(table.top_area_visible())
	assert_false(table.turn_order_visible())
	assert_eq(table.top_seat(), 1)


func test_active_player_highlight() -> void:
	var d := _fixture()
	d["activePlayerId"] = "2"
	d["turnNumber"] = 7
	feed.push(d)
	assert_true(table.opponent_panel(2).active, "il riquadro di chi è di turno")
	assert_false(table.opponent_panel(1).active)
	assert_false(table.opponent_panel(3).active)
	# Ordine dei turni dal giocatore di turno, tu come "Tu".
	assert_eq(table.turn_order_names(), ["Player C", "Player D", "Tu", "Player B"])
	assert_eq(table.turn_order_active(), 0)
	assert_string_contains(table.turn_order_text(), "turno 7")
	d["activePlayerId"] = "0"
	feed.push(d)
	assert_false(table.opponent_panel(2).active)
	assert_eq(table.turn_order_names(), ["Tu", "Player B", "Player C", "Player D"])


func test_focus_toggle() -> void:
	feed.push(_fixture())
	await get_tree().process_frame
	var p: OpponentPanel = table.opponent_panel(1)
	var before := p.get_global_rect()
	_click(p)
	await get_tree().process_frame
	assert_eq(table.focused_seat(), 1)
	assert_true(p.focused)
	var big := p.get_global_rect()
	assert_gt(big.size.x * big.size.y, before.size.x * before.size.y * 1.5, "ingrandito")
	assert_almost_eq(_center(p).x, table.size.x * 0.5, table.size.x * 0.05, "al centro")
	# Un clic su un altro riquadro sposta il fuoco.
	_click(table.opponent_panel(3))
	await get_tree().process_frame
	assert_eq(table.focused_seat(), 3)
	assert_false(p.focused)
	assert_eq(p.get_global_rect(), before, "tornato al suo posto")
	# Secondo clic sullo stesso: torna a posto.
	_click(table.opponent_panel(3))
	await get_tree().process_frame
	assert_eq(table.focused_seat(), -1)
	assert_false(table.opponent_panel(3).focused)


func test_commander_zone_shown() -> void:
	var d := _fixture()
	# Danno da comandante ricevuto da te (forma del sito: player.commanderDamage).
	d["players"][0]["commanderDamage"] = [
		{"fromCommanderCardId": 302, "fromCommanderName": "Marwyn, the Nurturer", "amount": 6}]
	feed.push(d)
	for seat in [1, 2, 3]:
		var cmd: Array = table.commander_views(seat)
		assert_eq(cmd.size(), 1, "solo il comandante, non 'Commander Effect'")
		assert_eq((cmd[0] as CardView).card.name, "Marwyn, the Nurturer")
		assert_true(table.opponent_panel(seat).is_ancestor_of(cmd[0]))
	assert_eq(table.commander_views(0).size(), 1, "il tuo comandante accanto al tuo ritratto")
	assert_same(table.view_for(100), table.commander_views(0)[0])
	assert_eq(table.opponent_panel(2).commander_damage_text(), "6")
	assert_eq(table.opponent_panel(1).commander_damage_text(), "0")
	assert_eq(table.opponent_panel(3).commander_damage_text(), "0")
	assert_string_contains(table.opponent_panel(1).counts_text(), "Mano 7")
	assert_string_contains(table.opponent_panel(1).counts_text(), "Grimorio 91")


func test_attack_arrow_goes_to_defender_panel() -> void:
	var d := _fixture()
	var bear := {"id": 777, "name": "Grizzly Bears", "types": ["Creature"], "tapped": true,
		"isAttacking": true, "attackingDefenderId": -4, "zone": "Battlefield"}
	d["players"][1]["battlefield"].append(bear)
	feed.push(d)
	await get_tree().process_frame
	var an := table.event_animator()
	var ev := {"type": "ATTACKERS_DECLARED", "playerIndex": "1", "attackerIds": [777]}
	assert_eq(an.attack_target(ev, 777), table.fx_point(3, "life"), "dal campo: attackingDefenderId -4 = posto 3")
	ev["defenderIndex"] = 2
	assert_eq(an.attack_target(ev, 777), table.fx_point(2, "life"), "defenderIndex ha la precedenza")
	bear.erase("attackingDefenderId")
	d["players"][1]["battlefield"][-1] = bear
	feed.push(d)
	ev.erase("defenderIndex")
	assert_eq(an.attack_target(ev, 777), table.fx_point(0, "life"), "un avversario attacca: verso di te")


func test_attack_defender_chosen_by_clicking_panel() -> void:
	var d := _fixture()
	d["activePlayerId"] = "0"
	d["players"][0]["battlefield"] = [{"id": 555, "name": "Grizzly Bears", "types": ["Creature"],
		"tapped": false, "zone": "Battlefield"}, {"id": 556, "name": "Elvish Mystic",
		"types": ["Creature"], "tapped": false, "zone": "Battlefield"}]
	d["pendingAction"] = {"type": "DECLARE_ATTACKERS", "message": "Declare attackers",
		"cardOptions": [{"id": 555, "name": "Grizzly Bears", "zone": "Battlefield", "types": ["Creature"]},
			{"id": 556, "name": "Elvish Mystic", "zone": "Battlefield", "types": ["Creature"]}],
		"modeOptions": [{"index": 0, "description": "Player B (Player)"},
			{"index": 1, "description": "Player C (Player)"},
			{"index": 2, "description": "Player D (Player)"}],
		"min": 0, "max": 2, "promptVersion": 9}
	var ctl := DecisionController.new()
	add_child_autofree(ctl)
	ctl.bind(feed, table)
	feed.push(d)
	await get_tree().process_frame
	table.card_clicked.emit(555, MOUSE_BUTTON_LEFT) # verso il primo difensore (Player B)
	table.player_clicked.emit(3, MOUSE_BUTTON_LEFT) # ora si attacca Player D
	table.card_clicked.emit(556, MOUSE_BUTTON_LEFT)
	var arrows := ctl.arrows()
	assert_eq(arrows.size(), 2)
	assert_eq(arrows[0]["to_seat"], 1)
	assert_eq(arrows[1]["to_seat"], 3)
	ctl.decision_bar().button("ATTACCA").pressed.emit()
	assert_eq(feed.sent, [{"type": "DECLARE_ATTACKERS", "attackers": [555, 556],
		"blockers": {"555": 0, "556": 2}}])
