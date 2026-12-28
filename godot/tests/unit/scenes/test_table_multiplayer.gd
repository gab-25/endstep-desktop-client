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
	# Il genitore dei test è spostato: il tavolo parte da 0,0 del viewport (per push_input).
	table.top_level = true
	table.global_position = Vector2.ZERO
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


## Clic vero attraverso il viewport, appena dentro il bordo superiore del riquadro (fuori da
## carte, pulsanti e ritratto).
func _push_click(c: Control) -> void:
	var r := c.get_global_rect()
	var at := r.position + Vector2(r.size.x * 0.5, 4.0)
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		get_viewport().push_input(ev)


## La freccia termina accanto alla vita del posto, senza coprirla.
func _assert_next_to_life(pt: Vector2, seat: int, msg: String) -> void:
	var r := table.life_label(seat).get_global_rect()
	assert_false(r.has_point(pt), msg + ": fuori dalla vita")
	assert_true(r.grow(24.0).has_point(pt), msg + ": accanto alla vita (%s, %s)" % [pt, r])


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
	_push_click(p)
	await get_tree().process_frame
	assert_eq(table.focused_seat(), 1)
	assert_true(p.focused)
	var big := p.get_global_rect()
	assert_gt(big.size.x * big.size.y, before.size.x * before.size.y * 1.5, "ingrandito")
	assert_almost_eq(_center(p).x, table.size.x * 0.5, table.size.x * 0.05, "al centro")
	# Un clic su un altro riquadro sposta il fuoco.
	_push_click(table.opponent_panel(3))
	await get_tree().process_frame
	assert_eq(table.focused_seat(), 3)
	assert_false(p.focused)
	assert_eq(p.get_global_rect(), before, "tornato al suo posto")
	# Secondo clic sullo stesso: torna a posto.
	_push_click(table.opponent_panel(3))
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
	_assert_next_to_life(an.attack_target(ev, 777), 3, "dal campo: attackingDefenderId -4 = posto 3")
	ev["defenderIndex"] = 2
	_assert_next_to_life(an.attack_target(ev, 777), 2, "defenderIndex ha la precedenza")
	bear.erase("attackingDefenderId")
	d["players"][1]["battlefield"][-1] = bear
	feed.push(d)
	ev.erase("defenderIndex")
	_assert_next_to_life(an.attack_target(ev, 777), 0, "un avversario attacca: verso di te")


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


func _dmg(amount: int, card_id: int, name := "Marwyn, the Nurturer") -> Array:
	return [{"fromCommanderCardId": card_id, "fromCommanderName": name, "amount": amount}]


func test_commander_damage_threshold_from_state() -> void:
	var d := _fixture()
	d["players"][0]["commanderDamage"] = _dmg(20, 302)
	feed.push(d)
	assert_eq(int(d["commanderDamageToLose"]), 21, "valore reale della fixture")
	assert_false(table.opponent_panel(2).is_lethal(), "20 su 21")
	d["players"][0]["commanderDamage"] = _dmg(21, 302)
	feed.push(d)
	assert_true(table.opponent_panel(2).is_lethal(), "21 su 21: letale")
	assert_false(table.opponent_panel(1).is_lethal())
	d["commanderDamageToLose"] = 30
	feed.push(d)
	assert_false(table.opponent_panel(2).is_lethal(), "soglia dallo stato")
	d.erase("commanderDamageToLose")
	feed.push(d)
	assert_true(table.opponent_panel(2).is_lethal(), "senza campo: 21")
	d["commanderDamageToLose"] = 0
	d["players"][0]["commanderDamage"] = _dmg(40, 302)
	feed.push(d)
	assert_false(table.opponent_panel(2).is_lethal(), "0 disattiva")
	assert_eq(table.opponent_panel(2).commander_damage_text(), "40")


func test_commander_owner_by_id_name_and_ambiguity() -> void:
	var d := _fixture()
	# Comandante di Player C sul campo (isCommander), non più nella zona di comando.
	var cz: Array = d["players"][2]["commandZone"]
	var cmd: Dictionary = cz.pop_front()
	cmd["id"] = 36
	cmd["zone"] = "Battlefield"
	d["players"][2]["battlefield"].append(cmd)
	d["players"][0]["commanderDamage"] = _dmg(6, 36)
	feed.push(d)
	assert_eq(table.opponent_panel(2).commander_damage_text(), "6", "per id, anche sul campo")
	assert_eq(table.opponent_panel(1).commander_damage_text(), "0")
	# Id sconosciuto e nome condiviso da più comandanti: non si attribuisce a caso.
	d["players"][0]["commanderDamage"] = _dmg(5, 999)
	feed.push(d)
	for seat in [1, 2, 3]:
		assert_eq(table.opponent_panel(seat).commander_damage_text(), "—", "ambiguo: posto %d" % seat)
	# Id sconosciuto ma nome unico tra i comandanti visibili (anche sul campo): quel posto.
	cmd["name"] = "Ezuri, Renegade Leader"
	d["players"][0]["commanderDamage"] = _dmg(4, 999, "Ezuri, Renegade Leader")
	feed.push(d)
	assert_eq(table.opponent_panel(2).commander_damage_text(), "4")
	assert_eq(table.opponent_panel(1).commander_damage_text(), "0")


func test_single_defender_option_arrow() -> void:
	var d := _fixture()
	d["activePlayerId"] = "0"
	d["players"][0]["battlefield"] = [{"id": 555, "name": "Grizzly Bears", "types": ["Creature"],
		"tapped": false, "zone": "Battlefield"}]
	d["pendingAction"] = {"type": "DECLARE_ATTACKERS", "message": "Declare attackers",
		"cardOptions": [{"id": 555, "name": "Grizzly Bears", "zone": "Battlefield", "types": ["Creature"]}],
		"modeOptions": [{"index": 0, "description": "Player D (Player)"}],
		"min": 0, "max": 1, "promptVersion": 9}
	var ctl := DecisionController.new()
	add_child_autofree(ctl)
	ctl.bind(feed, table)
	feed.push(d)
	table.card_clicked.emit(555, MOUSE_BUTTON_LEFT)
	assert_eq(ctl.arrows()[0]["to_seat"], 3, "unico difensore indicato: Player D")
	ctl.decision_bar().button("ATTACCA").pressed.emit()
	assert_eq(feed.sent, [{"type": "DECLARE_ATTACKERS", "attackers": [555]}], "senza blockers")


func test_alpha_strike_keeps_assigned_defenders() -> void:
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
	table.card_clicked.emit(555, MOUSE_BUTTON_LEFT) # Player B
	table.player_clicked.emit(3, MOUSE_BUTTON_LEFT) # ora Player D
	var key := InputEventKey.new()
	key.keycode = KEY_A
	key.pressed = true
	assert_true(ctl.handle_key(key), "A: tutte")
	ctl.decision_bar().button("ATTACCA").pressed.emit()
	assert_eq(feed.sent, [{"type": "DECLARE_ATTACKERS", "attackers": [555, 556],
		"blockers": {"555": 0, "556": 2}}], "555 resta su Player B")


func test_preview_moves_right_for_left_panel() -> void:
	var d := _fixture()
	d["players"][0]["battlefield"] = [{"id": 555, "name": "Grizzly Bears", "types": ["Creature"],
		"tapped": false, "zone": "Battlefield"}]
	feed.push(d)
	await get_tree().process_frame
	var left: CardView = table.land_views(1)[0]
	left.hovered.emit(left.card.id, true)
	assert_eq(table.preview_side(), "right", "carta del riquadro di sinistra")
	left.hovered.emit(left.card.id, false)
	var mine := table.view_for(555)
	mine.hovered.emit(555, true)
	assert_eq(table.preview_side(), "left")
	var right: CardView = table.land_views(3)[0]
	right.hovered.emit(right.card.id, true)
	assert_eq(table.preview_side(), "left", "riquadro di destra: anteprima a sinistra")


## podSize del sito al massimo 4; Duel Commander è un 1 contro 1 con la zona di comando.
func test_duel_commander_1v1_command_zone() -> void:
	var d := _fixture()
	(d["players"] as Array).resize(2)
	feed.push(d)
	assert_eq(table.opponent_seats(), [])
	assert_true(table.top_area_visible())
	for seat in [0, 1]:
		var cmd: Array = table.commander_views(seat)
		assert_eq(cmd.size(), 1, "comandante del posto %d" % seat)
		assert_eq((cmd[0] as CardView).card.name, "Marwyn, the Nurturer")
		assert_true((cmd[0] as CardView).is_visible_in_tree())
	assert_eq(table.life_text(1), "40")
