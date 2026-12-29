extends GutTest
## Scala delle fasi condivisa (mockup-partita-fasi-arena-h9, combattimento sempre esploso): 9
## icone sopra il bottone principale, stop arancioni/blu con il giro dei clic, gruppi inizio e
## fine, scala aperta sui 12 passaggi (mouse o tasto L), NEXT con la destinazione (F4 nel suggerimento) per passare
## il turno, sola lettura per spettatori e replay, nessuna sovrapposizione con barra, mano e pila.

const SettingsScript := preload("res://src/services/settings.gd")
const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"
const MY0 := ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"]
const OPP0 := ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"]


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
		state = GameState.from_dict(d)
		prompt = state.pending_action
		can_act = prompt != null and local_seat >= 0
		state_changed.emit(state)
		prompt_changed.emit(prompt)
	func send_action(a: Dictionary) -> bool:
		sent.append(a)
		can_act = false
		return true


## Come MatchService: ha set_phase_stops.
class FakeLiveFeed:
	extends FakeFeed
	var stops: Array = []
	func set_phase_stops(my_turn: Array, opp_turn: Array, _apu: Dictionary = {"mode": "none"}) -> void:
		stops.append([my_turn, opp_turn])


class FakeSettings:
	extends Node
	var over: Dictionary = {}
	var writes: Array = []
	func get_value(section: String, key: String) -> Variant:
		var k := section + "." + key
		if over.has(k):
			return over[k]
		return SettingsScript.DEFAULTS.get(section, {}).get(key)
	func set_value(section: String, key: String, value: Variant) -> void:
		over[section + "." + key] = value
		writes.append([section, key, value])


var cat: FakeCatalog


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)


func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false, "zone": "Battlefield"}
	d.merge(extra, true)
	return d


func _state(n := 2, active := "1", step := "MAIN1", hand_n := 0, pending: Variant = null) -> Dictionary:
	var players: Array = []
	var hand: Array = []
	for i in hand_n:
		hand.append(_card(100 + i, "Bear", {"zone": "Hand"}))
	for i in n:
		players.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40,
			"handSize": hand.size() if i == 1 else 0, "hand": hand if i == 1 else [],
			"battlefield": [], "graveyard": [], "exile": []})
	return {"gameId": "g", "phase": step, "step": step, "turnNumber": 3, "sequenceNumber": 1,
		"activePlayerId": active, "priorityPlayerId": "1", "players": players, "stack": [],
		"pendingAction": pending}


func _priority(pv := 10) -> Dictionary:
	return {"type": "PRIORITY", "message": "", "cardOptions": [], "promptVersion": pv}


func _viewport(sz := Vector2i(1600, 900)) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	add_child_autofree(vp)
	return vp


func _table(feed: GameFeed, sz := Vector2i(1600, 900)) -> Table:
	var t: Table = load("res://scenes/game/table.tscn").instantiate()
	t.catalog = cat
	_viewport(sz).add_child(t)
	t.set_feed(feed)
	return t


func _live(seat := 1) -> FakeLiveFeed:
	var f := FakeLiveFeed.new()
	f.local_seat = seat
	add_child_autofree(f)
	return f


func _controller(feed: GameFeed, t: Table, settings: Node) -> DecisionController:
	var ctl := DecisionController.new()
	ctl.settings = settings
	add_child_autofree(ctl)
	ctl.bind(feed, t)
	return ctl


func _settings() -> FakeSettings:
	var s := FakeSettings.new()
	add_child_autofree(s)
	return s


func _click_at(l: PhaseLadder, i: int) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = l.cell_rect(i).get_center()
	l._gui_input(ev)


func _key_l() -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = KEY_L
	ev.pressed = true
	return ev


# --- mappa ------------------------------------------------------------------------------------

func test_group_mapping() -> void:
	assert_eq(PhaseLadder.KEYS.size(), 12)
	assert_eq(PhaseLadder.MINI.size(), 9, "combattimento sempre esploso: 9 icone")
	assert_eq(PhaseLadder.MINI_LABELS, ["Beginning", "Main 1", "Begin Combat", "Attackers",
		"Blockers", "Damage", "End Combat", "Main 2", "End"])
	assert_eq(PhaseLadder.group_keys(0), ["UPKEEP", "DRAW"], "inizio: Untap non si ferma")
	assert_eq(PhaseLadder.group_keys(1), ["MAIN1"])
	assert_eq(PhaseLadder.group_keys(3), ["DECLARE_ATTACKERS"])
	assert_eq(PhaseLadder.group_keys(6), ["END_COMBAT"])
	assert_eq(PhaseLadder.group_keys(8), ["END_STEP", "CLEANUP"])
	assert_eq(PhaseLadder.mini_of(0), 0)
	assert_eq(PhaseLadder.mini_of(2), 0)
	assert_eq(PhaseLadder.mini_of(5), 3)
	assert_eq(PhaseLadder.mini_of(11), 8)
	assert_eq(PhaseLadder.group_of(7), 2, "fase del turno: combattimento")
	assert_false(PhaseLadder.stoppable(0))
	assert_eq(PhaseLadder.step_index("COMBAT_FIRST_STRIKE_DAMAGE", "COMBAT_FIRST_STRIKE_DAMAGE"), 7)
	for s in 4:
		assert_eq(PhaseLadder.next_state(s), (s + 1) % 4)


func test_one_shared_ladder_no_rows() -> void:
	var feed := _live(0)
	var t := _table(feed)
	_controller(feed, t, _settings())
	feed.push(_state(4, "2", "COMBAT_DECLARE_ATTACKERS"))
	await wait_process_frames(2)
	assert_eq(t.find_children("*", "PhaseLadder", true, false).size(), 1, "una sola scala")
	for seat in [1, 2, 3]:
		assert_eq(t.opponent_panel(seat).find_children("*", "PhaseLadder", true, false).size(), 0)
	assert_false(t.has_method("phase_row"))
	var l := t.phase_ladder()
	assert_eq(l.current, 5)
	assert_eq(l.current_name(), "ATTACKERS", "nome del passaggio corrente sotto l'icona")
	assert_eq(l.turn_text, "P2'S TURN · 3")
	feed.push(_state(4, "0", "MAIN2"))
	assert_eq(l.turn_text, "YOUR TURN · 3")
	assert_eq(l.current_name(), "MAIN 2")


# --- clic e invii -----------------------------------------------------------------------------

func test_click_cycles_states_and_sends_once() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.push(_state())
	await wait_process_frames(2)
	assert_eq(feed.stops.size(), 1, "invio iniziale come prima")
	var l := t.phase_ladder()
	assert_true(l.editable)
	assert_eq(l.group_state(1), PhaseLadder.MINE, "Main 1: stop nel tuo turno (impostazioni)")
	# Clic vero su Main 1: tuo → avversario.
	_click_at(l, 1)
	assert_eq(feed.stops.size(), 2, "un invio per clic")
	assert_eq(feed.stops[1][0], ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_eq(feed.stops[1][1], ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	assert_eq(settings.over["gameplay.stops_my_turn"], feed.stops[1][0])
	assert_eq(settings.over["gameplay.stops_opp_turn"], feed.stops[1][1])
	assert_eq(l.group_state(1), PhaseLadder.THEIRS)
	# avversario → entrambi.
	l.click(1)
	assert_eq(feed.stops.size(), 3)
	assert_eq(feed.stops[2][0], MY0)
	assert_eq(feed.stops[2][1], feed.stops[1][1])
	assert_eq(l.group_state(1), PhaseLadder.BOTH)
	# entrambi → nessuno.
	l.click(1)
	assert_false(feed.stops[3][0].has("MAIN1"))
	assert_false(feed.stops[3][1].has("MAIN1"))
	assert_eq(l.group_state(1), PhaseLadder.NONE)
	# nessuno → tuo.
	l.click(1)
	assert_eq(feed.stops[4][0], MY0)
	assert_eq(feed.stops[4][1], OPP0)
	assert_eq(feed.stops.size(), 5)
	assert_eq(feed.sent, [], "niente azioni di gioco (niente promptVersion)")


func test_combat_icon_sets_its_single_step() -> void:
	var feed := _live(1)
	var t := _table(feed)
	_controller(feed, t, _settings())
	feed.push(_state())
	await wait_process_frames(2)
	var l := t.phase_ladder()
	assert_eq(l.group_state(3), PhaseLadder.BOTH, "attaccanti: stop in tutti e due i turni")
	l.click(3) # entrambi → nessuno, solo DECLARE_ATTACKERS
	assert_eq(feed.stops[-1][0], ["MAIN1", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_eq(feed.stops[-1][1], ["DECLARE_BLOCKERS", "END_STEP"])
	l.click(5) # danno: nessuno → tuo
	assert_eq(feed.stops[-1][0], ["MAIN1", "DECLARE_BLOCKERS", "COMBAT_DAMAGE", "MAIN2", "END_STEP"])
	assert_eq(feed.stops.size(), 3)


func test_group_click_sets_all_its_steps() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.push(_state())
	await wait_process_frames(2)
	var l := t.phase_ladder()
	# Inizio: nessuno → tuo, su upkeep e draw insieme, un solo invio.
	l.click(0)
	assert_eq(feed.stops.size(), 2)
	assert_eq(feed.stops[1][0], ["UPKEEP", "DRAW", "MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_eq(feed.stops[1][1], OPP0)
	assert_eq(settings.writes.size(), 1, "si salva solo la lista cambiata")
	# Fine: mostra l'unione (END_STEP in tutti e due) → nessuno su end step e cleanup.
	assert_eq(l.group_state(8), PhaseLadder.BOTH)
	l.click(8)
	assert_false(feed.stops[2][0].has("END_STEP"))
	assert_false(feed.stops[2][1].has("END_STEP"))
	l.click(8) # → tuo: end step e cleanup
	assert_eq(feed.stops[3][0].slice(-2), ["END_STEP", "CLEANUP"])
	assert_eq(feed.stops.size(), 4)


func test_expanded_ladder_per_step() -> void:
	var feed := _live(1)
	var t := _table(feed)
	_controller(feed, t, _settings())
	feed.push(_state())
	await wait_process_frames(2)
	var l := t.phase_ladder()
	var closed := l.get_combined_minimum_size().x
	assert_eq(l.cell_rects().size(), 9)
	l.set_hovered(true)
	assert_true(l.expanded(), "si apre con il mouse sopra")
	assert_eq(l.cell_rects().size(), 12)
	assert_gt(l.get_combined_minimum_size().x, closed)
	# Nome al passaggio del mouse.
	var mv := InputEventMouseMotion.new()
	mv.position = l.cell_rect(2).get_center()
	l._gui_input(mv)
	assert_eq(l.label_text(), "DRAW")
	assert_eq(l.tooltip_for(2), "Draw\nNo stop\nClick to change")
	assert_eq(l.tooltip_for(0), "Untap\nNo stop in this step")
	# Clic su Draw: solo DRAW.
	_click_at(l, 2)
	assert_eq(feed.stops[-1][0], ["DRAW", "MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	# Cleanup: nessuno → tuo, senza toccare end step.
	l.click(11)
	assert_eq(feed.stops[-1][0].slice(-2), ["END_STEP", "CLEANUP"])
	assert_eq(feed.stops[-1][1], OPP0)
	# Untap: nessun invio.
	var n := feed.stops.size()
	l.click(0)
	assert_eq(feed.stops.size(), n)
	l.set_hovered(false)
	assert_false(l.expanded())
	assert_eq(l.tooltip_for(0), "Beginning\nStops on your turn\nClick to change\nHover or press L for single steps")


func test_l_key_toggles_but_not_while_typing() -> void:
	var vp := _viewport()
	var s: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s.catalog = cat
	s.match_id = "m"
	vp.add_child(s)
	var feed := _live(1)
	s.open_feed(feed)
	feed.push(_state())
	await wait_process_frames(2)
	var l := s.table().phase_ladder()
	vp.push_input(_key_l())
	assert_true(l.pinned, "L apre la scala")
	assert_true(l.expanded())
	vp.push_input(_key_l())
	assert_false(l.pinned, "L la richiude")
	var field := s.chat().input_field()
	s.chat().set_open(true)
	field.grab_focus()
	await wait_process_frames(1)
	assert_true(field.has_focus())
	vp.push_input(_key_l())
	assert_false(l.pinned, "niente L mentre si scrive in chat")
	assert_false(l.handle_key(_key_l()))
	field.release_focus()
	var shift := _key_l()
	shift.shift_pressed = true
	assert_false(l.handle_key(shift))
	assert_true(l.handle_key(_key_l()))


# --- NEXT e ▶▶ --------------------------------------------------------------------------------

func test_next_subtitle() -> void:
	assert_eq(DecisionController.next_hint(1, true, false, false), "To Main 1")
	assert_eq(DecisionController.next_hint(3, true, false, false), "To Combat")
	assert_eq(DecisionController.next_hint(5, true, false, false), "To Main 2")
	assert_eq(DecisionController.next_hint(9, true, false, false), "To End Step")
	assert_eq(DecisionController.next_hint(10, true, false, false), "To Opponent's Turn")
	assert_eq(DecisionController.next_hint(10, false, false, true), "To Your Turn")
	assert_eq(DecisionController.next_hint(11, false, false, false), "To Next Turn")
	assert_eq(DecisionController.next_hint(3, true, true, false), "Resolve", "con la pila si risolve")
	var feed := _live(1)
	var t := _table(feed)
	var ctl := _controller(feed, t, _settings())
	feed.push(_state(2, "1", "MAIN1", 0, _priority()))
	var bar := ctl.decision_bar()
	assert_eq(bar.primary_button().text, "NEXT")
	assert_eq(bar.primary_hint(), "To Combat")
	feed.push(_state(2, "0", "END_OF_TURN", 0, _priority(11)))
	assert_eq(bar.primary_hint(), "To Your Turn")
	var st := _state(2, "1", "MAIN2", 0, _priority(12))
	st["stack"] = [{"id": 900, "name": "Lightning Bolt", "controllerId": "0"}]
	feed.push(st)
	assert_eq(bar.primary_hint(), "Resolve")
	# Le decisioni che non sono priorità tengono i loro bottoni.
	feed.push(_state(2, "1", "COMBAT_DECLARE_ATTACKERS", 0, {"type": "DECLARE_ATTACKERS",
		"message": "Declare attackers", "cardOptions": [], "promptVersion": 13}))
	assert_eq(bar.primary_button().text, "ATTACK")
	assert_eq(bar.primary_hint(), "")
	assert_null(_pass_turn_button(bar))


func _pass_turn_button(bar: DecisionBar) -> Button:
	for b in bar.find_children("*", "Button", true, false):
		if b.has_meta("pass_turn") and b.is_visible_in_tree() and not b.is_queued_for_deletion():
			return b
	return null


func test_no_pass_turn_button_and_f4_hint() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var ctl := _controller(feed, t, _settings())
	feed.push(_state(2, "1", "MAIN1", 0, _priority(20)))
	var bar := ctl.decision_bar()
	assert_null(_pass_turn_button(bar), "niente ▶▶: il sito non ce l'ha")
	assert_string_contains(bar.primary_button().tooltip_text, "F4")


func test_pass_turn_yields_the_turn() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var ctl := _controller(feed, t, _settings())
	feed.push(_state(2, "1", "MAIN1", 0, _priority(20)))
	var bar := ctl.decision_bar()
	ctl.pass_turn()
	assert_eq(feed.sent, [GameActions.pass_priority()], "un solo passaggio")
	assert_true(ctl.yield_turn)
	assert_eq(bar.message_text(), "Auto-passing")
	ctl.pass_turn()
	assert_eq(feed.sent.size(), 1, "mai due invii per la stessa richiesta")
	# Priorità successiva nello stesso turno: passa da sola, una volta.
	feed.push(_state(2, "1", "COMBAT_BEGIN", 0, _priority(21)))
	assert_eq(feed.sent.size(), 2)
	# Turno nuovo: la cessione finisce.
	var st := _state(2, "0", "UPKEEP", 0, _priority(22))
	st["turnNumber"] = 4
	feed.push(st)
	assert_eq(feed.sent.size(), 2)
	assert_false(ctl.yield_turn)


# --- sola lettura -----------------------------------------------------------------------------

func test_spectator_ladder_is_read_only() -> void:
	var feed := _live(-1)
	var t := _table(feed)
	var settings := _settings()
	var ctl := _controller(feed, t, settings)
	feed.push(_state(2, "1"))
	var l := t.phase_ladder()
	assert_true(l.visible)
	assert_false(l.editable)
	assert_eq(l.stops_my, [])
	assert_eq(l.stops_opp, [])
	assert_eq(l.turn_text, "P1'S TURN · 3", "niente \"your\" per lo spettatore")
	l.click(1)
	l.pinned = true
	l.click(2)
	assert_eq(l.tooltip_for(5), "Attackers", "solo il nome")
	assert_eq(feed.stops, [])
	assert_eq(settings.writes, [])
	assert_false(ctl.decision_bar().visible, "niente NEXT")


func test_replay_ladder_is_read_only() -> void:
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))
	var t := _table(feed)
	var settings := _settings()
	var ctl := _controller(feed, t, settings)
	while feed.current_position()["frame_index"] < 545:
		var before: int = feed.current_position()["frame_index"]
		feed.step(1)
		if feed.current_position()["frame_index"] == before:
			break
	var l := t.phase_ladder()
	assert_eq(l.current, 6, "segue il passaggio del replay")
	assert_false(l.editable)
	assert_eq(l.group_state(4), PhaseLadder.NONE, "nessun puntino")
	l.click(4)
	assert_eq(settings.writes, [])
	assert_false(ctl.decision_bar().visible, "niente NEXT")


# --- disposizione -----------------------------------------------------------------------------

func _check_layout(sz: Vector2i, n_players: int) -> void:
	var vp := _viewport(sz)
	var s: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s.catalog = cat
	s.match_id = "m"
	vp.add_child(s)
	var feed := _live(1 if n_players == 2 else 0)
	s.open_feed(feed)
	var st := _state(n_players, "1", "MAIN1", 8, _priority())
	st["stack"] = [{"id": 900, "name": "Lightning Bolt", "controllerId": "0"},
		{"id": 901, "name": "Counterspell", "controllerId": "1"}]
	if n_players > 2:
		st["players"][0]["hand"] = st["players"][1]["hand"]
		st["players"][0]["handSize"] = 8
		st["players"][1]["hand"] = []
		st["activePlayerId"] = "0"
		st["priorityPlayerId"] = "0"
	feed.push(st)
	await wait_process_frames(4)
	var t := s.table()
	var l := t.phase_ladder()
	var why := "%s, %d giocatori" % [sz, n_players]
	assert_true(l.is_visible_in_tree(), why)
	var r := l.collapsed_global_rect()
	var win := Rect2(Vector2.ZERO, Vector2(sz))
	assert_true(win.encloses(l.get_global_rect()), "dentro la finestra " + why)
	var bar := t.decision_anchor().get_child(0) as DecisionBar
	assert_true(bar.visible, why)
	var prompt := bar.get_node("Box/Prompt") as Control
	var footer := bar.get_node("Box/Footer") as Control
	assert_false(r.intersects(prompt.get_global_rect()), "non copre il messaggio %s: %s / %s" % [why, r, prompt.get_global_rect()])
	assert_false(r.intersects(footer.get_global_rect()), "non copre i bottoni " + why)
	assert_lte(r.end.y, footer.get_global_rect().position.y, "sopra i bottoni " + why)
	assert_gte(r.position.y, prompt.get_global_rect().end.y, "sotto il messaggio " + why)
	# La riga del turno e il nome del passaggio stanno dentro la scala.
	assert_eq(l.turn_text, "YOUR TURN · 3", why)
	var stack := t.stack_panel()
	assert_true(stack.is_visible_in_tree(), why)
	assert_gte(stack.get_parent().size.y, 60.0 * sz.y / 900.0, "la pila ha spazio " + why)
	var stack_r := (stack.get_parent() as Control).get_global_rect()
	assert_false(r.intersects(stack_r), "non copre la pila %s: %s / %s" % [why, r, stack_r])
	assert_false(prompt.get_global_rect().intersects(stack_r), "il messaggio non copre la pila " + why)
	var log_r := t.game_log().get_global_rect()
	assert_false(prompt.get_global_rect().intersects(log_r), "il messaggio non copre il registro " + why)
	var cards: Array = []
	for v in t.hand_views(feed.local_seat):
		cards.append(v)
	assert_eq(cards.size(), 8, why)
	for v: CardView in cards:
		assert_false(r.intersects(v.global_bounds()), "non copre la mano %s: %s / %s" % [why, r, v.global_bounds()])
	var hv: CardView = cards[cards.size() - 1]
	hv.hovered.emit(hv.card.id, true)
	await wait_process_frames(30)
	for v: CardView in cards:
		assert_false(r.intersects(v.global_bounds()), "non copre la mano sollevata %s" % why)


func test_layout_1600() -> void:
	await _check_layout(Vector2i(1600, 900), 2)


func test_layout_1280() -> void:
	await _check_layout(Vector2i(1280, 720), 2)


func test_layout_4p() -> void:
	await _check_layout(Vector2i(1600, 900), 4)
	await _check_layout(Vector2i(1280, 720), 4)
