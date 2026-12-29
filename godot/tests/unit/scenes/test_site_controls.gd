extends GutTest
## Controlli del sito portati nel client: 1st Strike nella scala delle fasi, riquadro Auto-pass
## (End of turn [E], Before my turn [B], Action / end step [R]), HOLD (Ctrl+Shift,
## SET_AUTO_YIELDS e autoPassAfter come il sito), tasti numerici sulle opzioni, "YOUR MOVE" sul
## ritratto locale e disposizione del gruppo in basso a destra senza sovrapposizioni.

const SettingsScript := preload("res://src/services/settings.gd")
const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"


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


## Come MatchService: ha set_phase_stops e set_auto_yields; registra tutto.
class FakeLiveFeed:
	extends GameFeed
	var sent: Array = []
	var stops: Array = []
	var yields: Array = []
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
	func set_phase_stops(my_turn: Array, opp_turn: Array, _apu: Dictionary = {"mode": "none"}) -> void:
		stops.append([my_turn, opp_turn])
	func set_auto_yields(disabled: bool, always_order: bool) -> void:
		yields.append(MatchService.auto_yields_payload(disabled, always_order))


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


func _priority(pv := 10, options: Array = []) -> Dictionary:
	return {"type": "PRIORITY", "message": "", "cardOptions": options, "promptVersion": pv}


func _viewport(sz := Vector2i(1600, 900)) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	add_child_autofree(vp)
	return vp


func _live(seat := 1) -> FakeLiveFeed:
	var f := FakeLiveFeed.new()
	f.local_seat = seat
	add_child_autofree(f)
	return f


func _settings() -> FakeSettings:
	var s := FakeSettings.new()
	add_child_autofree(s)
	return s


## Tavolo e controller veri in una finestra della misura data.
func _setup(feed: GameFeed, settings: Node, sz := Vector2i(1600, 900)) -> Array:
	var t: Table = load("res://scenes/game/table.tscn").instantiate()
	t.catalog = cat
	_viewport(sz).add_child(t)
	t.set_feed(feed)
	var ctl := DecisionController.new()
	ctl.settings = settings
	add_child_autofree(ctl)
	ctl.bind(feed, t)
	return [t, ctl]


## GameScreen vero (tastiera dal viewport, chat), con le impostazioni finte.
func _screen(feed: GameFeed, settings: Node, sz := Vector2i(1600, 900)) -> Array:
	var vp := _viewport(sz)
	var s: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s.catalog = cat
	s.match_id = "m"
	vp.add_child(s)
	s.decision_controller().settings = settings
	s.open_feed(feed)
	return [vp, s]


func _key(code: Key, ctrl := false, shift := false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	return ev


# --- 1st Strike -------------------------------------------------------------------------------

func test_first_strike_mapping_like_the_site() -> void:
	assert_eq(PhaseLadder.KEYS.find("FIRST_STRIKE_DAMAGE"), 7, "tra i bloccanti e il danno")
	assert_eq(PhaseLadder.KEYS[6], "DECLARE_BLOCKERS")
	assert_eq(PhaseLadder.KEYS[8], "COMBAT_DAMAGE")
	assert_eq(PhaseLadder.LABELS[7], "1st Strike")
	assert_eq(PhaseLadder.step_index("COMBAT_FIRST_STRIKE_DAMAGE", "COMBAT_FIRST_STRIKE_DAMAGE"), 7)
	assert_eq(PhaseLadder.step_index("FIRST_STRIKE_DAMAGE", ""), 7)
	assert_eq(PhaseLadder.step_index("COMBAT_DAMAGE", "COMBAT_DAMAGE"), 8)
	assert_eq(PhaseLadder.mini_of(7), 5, "icona propria anche nella scala chiusa")
	assert_eq(PhaseLadder.group_keys(5), ["FIRST_STRIKE_DAMAGE"])
	assert_eq(PhaseLadder.group_of(7), 2)
	assert_true(PhaseLadder.stoppable(7))
	assert_false(DecisionController.DEFAULT_STOPS_MY.has("FIRST_STRIKE_DAMAGE"), "come i default del sito")
	assert_false(DecisionController.DEFAULT_STOPS_OPP.has("FIRST_STRIKE_DAMAGE"))


func test_first_strike_stop_in_both_modes() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	var t: Table = r[0]
	feed.push(_state(2, "1", "COMBAT_FIRST_STRIKE_DAMAGE"))
	await wait_process_frames(2)
	var l := t.phase_ladder()
	assert_eq(l.current, 7)
	assert_eq(l.current_name(), "1ST STRIKE")
	assert_eq(l.cell_rects().size(), 10)
	assert_eq(l.tooltip_for(5), "1st Strike\nNo stop\nClick to change")
	# Chiusa: nessuno → tuo, in ordine di turno tra i bloccanti e il danno.
	l.click(5)
	assert_eq(feed.stops[-1][0], ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "FIRST_STRIKE_DAMAGE",
		"MAIN2", "END_STEP"])
	assert_eq(l.group_state(5), PhaseLadder.MINE)
	# Aperta: tuo → avversario sul passaggio 7.
	l.pinned = true
	assert_eq(l.cell_rects().size(), 13)
	assert_eq(l.tooltip_for(7), "1st Strike\nStops on your turn\nClick to change")
	l.click(7)
	assert_false(feed.stops[-1][0].has("FIRST_STRIKE_DAMAGE"))
	assert_eq(feed.stops[-1][1], ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "FIRST_STRIKE_DAMAGE", "END_STEP"])
	assert_eq(feed.sent, [], "niente azioni di gioco")


# --- Auto-pass --------------------------------------------------------------------------------

func test_auto_pass_buttons_toggle_modes() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	var t: Table = r[0]
	var ctl: DecisionController = r[1]
	feed.push(_state(2, "1", "MAIN1"))
	await wait_process_frames(2)
	var ap := t.auto_pass_panel()
	assert_true(ap.visible, "visibile per il giocatore dal vivo")
	var labels: Array = []
	for m in AutoPassPanel.MODES:
		labels.append(ap.button_for(m[0]).text)
	assert_eq(labels, ["END OF TURN", "BEFORE MY TURN", "ACTION / END STEP"], "etichette del sito")
	assert_eq([ap.key_for("end_turn"), ap.key_for("before_my_turn"), ap.key_for("action")], ["E", "B", "R"])
	assert_eq(KeyBadge.key_of(ap.hold_button()), "⌃⇧")
	# Senza richiesta: si arma, nessun invio.
	ap.button_for("end_turn").pressed.emit()
	assert_eq(ctl.auto_pass_until, "end_turn")
	await wait_process_frames(1)
	assert_eq(ap.active_mode(), "end_turn", "il modo attivo è evidenziato")
	assert_eq(feed.sent, [])
	# Un altro modo lo sostituisce, lo stesso lo spegne.
	ap.button_for("action").pressed.emit()
	assert_eq(ctl.auto_pass_until, "action")
	ap.button_for("action").pressed.emit()
	assert_eq(ctl.auto_pass_until, "")
	await wait_process_frames(1)
	assert_eq(ap.active_mode(), "")
	# Con una priorità in corso: passa subito, una volta sola, e la barra lo dice.
	feed.push(_state(2, "1", "MAIN1", 0, _priority(30)))
	ap.button_for("before_my_turn").pressed.emit()
	assert_eq(feed.sent, [GameActions.pass_priority()])
	assert_eq(ctl.decision_bar().message_text(), "Auto-passing")
	assert_eq(ctl.decision_bar().sub_text(), "until the end of your opponent's turn")
	ap.button_for("end_turn").pressed.emit()
	assert_eq(feed.sent.size(), 1, "mai due invii per la stessa richiesta")
	assert_eq(ctl.auto_pass_until, "end_turn")
	# Spento dal bottone: la barra non dice più "Auto-passing".
	ap.button_for("end_turn").pressed.emit()
	assert_eq(ctl.decision_bar().message_text(), "Auto-pass stopped")


func test_auto_pass_keys_light_the_buttons() -> void:
	var feed := _live(1)
	var settings := _settings()
	var r := _screen(feed, settings)
	var vp: SubViewport = r[0]
	var s: GameScreen = r[1]
	feed.push(_state(2, "1", "MAIN1"))
	await wait_process_frames(2)
	var ap := s.table().auto_pass_panel()
	vp.push_input(_key(KEY_B))
	await wait_process_frames(1)
	assert_eq(s.decision_controller().auto_pass_until, "before_my_turn")
	assert_eq(ap.active_mode(), "before_my_turn")
	vp.push_input(_key(KEY_B))
	await wait_process_frames(1)
	assert_eq(ap.active_mode(), "", "lo stesso tasto lo spegne")


func test_auto_pass_hidden_for_spectators_and_replays() -> void:
	var spec := _live(-1)
	var r := _setup(spec, _settings())
	spec.push(_state(2, "1"))
	await wait_process_frames(2)
	var ap: AutoPassPanel = (r[0] as Table).auto_pass_panel()
	assert_false(ap.visible, "niente riquadro per lo spettatore")
	(r[1] as DecisionController).toggle_auto_pass("end_turn")
	(r[1] as DecisionController).toggle_hold()
	assert_eq((r[1] as DecisionController).auto_pass_until, "")
	assert_false((r[1] as DecisionController).hold)
	assert_eq(spec.yields, [])
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))
	var r2 := _setup(feed, _settings())
	feed.step(40)
	await wait_process_frames(2)
	assert_false((r2[0] as Table).auto_pass_panel().visible, "niente riquadro nei replay")
	assert_false((r2[0] as Table).your_move_badge().visible)


# --- HOLD -------------------------------------------------------------------------------------

func test_hold_toggle_sends_auto_yields_like_the_site() -> void:
	var feed := _live(1)
	var settings := _settings()
	var r := _setup(feed, settings)
	var t: Table = r[0]
	var ctl: DecisionController = r[1]
	var opts := [{"id": 100, "name": "Bear", "zone": "Hand"}]
	feed.push(_state(2, "1", "MAIN1", 1, _priority(40, opts)))
	await wait_process_frames(2)
	assert_eq(feed.yields, [], "spento: nessun SET_AUTO_YIELDS (default del server)")
	var ap := t.auto_pass_panel()
	ap.hold_button().pressed.emit()
	assert_true(ctl.hold)
	assert_eq(settings.over["gameplay.hold_priority"], true, "resta per le prossime partite")
	assert_eq(feed.yields, [{"type": "SET_AUTO_YIELDS", "autoYieldAbilityKeys": [], "triggerAccept": [],
		"triggerDecline": [], "autoYieldsDisabled": true, "alwaysOrderGraveyard": true}])
	await wait_process_frames(1)
	assert_true(ap.holding(), "spia accesa")
	assert_string_contains(ap.hold_button().tooltip_text, "Holding priority")
	assert_eq(feed.sent, [], "HOLD non è un'azione di gioco")
	# Carta giocata con HOLD: si tiene la priorità.
	t.card_clicked.emit(100, MOUSE_BUTTON_LEFT)
	assert_eq(feed.sent, [GameActions.play_card(100, -1, false)])
	assert_eq(feed.sent[0]["autoPassAfter"], false)
	# Spento: autoYieldsDisabled false, senza alwaysOrderGraveyard (come il sito).
	ctl.toggle_hold()
	assert_eq(feed.yields.size(), 2, "un invio per cambio")
	assert_eq(feed.yields[1], {"type": "SET_AUTO_YIELDS", "autoYieldAbilityKeys": [], "triggerAccept": [],
		"triggerDecline": [], "autoYieldsDisabled": false})
	assert_eq(settings.over["gameplay.hold_priority"], false)


func test_hold_plays_with_auto_pass_when_off() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	feed.push(_state(2, "1", "MAIN1", 1, _priority(41, [{"id": 100, "name": "Bear", "zone": "Hand"}])))
	(r[0] as Table).card_clicked.emit(100, MOUSE_BUTTON_LEFT)
	assert_eq(feed.sent, [GameActions.play_card(100)])
	assert_eq(feed.sent[0]["autoPassAfter"], true)


func test_hold_pauses_stack_yields_and_is_resent_for_a_new_game() -> void:
	var feed := _live(1)
	var settings := _settings()
	settings.over["gameplay.hold_priority"] = true
	var r := _setup(feed, settings)
	var ctl: DecisionController = r[1]
	assert_true(ctl.hold, "letto dalle impostazioni")
	var st := _state(2, "0", "MAIN1", 0, _priority(50))
	st["stack"] = [{"id": 900, "name": "Lightning Bolt", "controllerId": "0"}]
	feed.push(st)
	assert_eq(feed.stops.size(), 1)
	assert_eq(feed.yields.size(), 1, "con HOLD acceso lo stato va al server con gli stop")
	assert_eq(feed.yields[0]["autoYieldsDisabled"], true)
	# F3 (cessione sulla pila) in pausa: niente passaggio automatico.
	ctl.yield_always = true
	feed.push(_dup_with_pv(st, 51))
	assert_eq(feed.sent, [], "HOLD mette in pausa le cessioni")
	ctl.toggle_hold()
	feed.push(_dup_with_pv(st, 52))
	assert_eq(feed.sent, [GameActions.pass_priority()], "senza HOLD la cessione riprende")
	await wait_process_frames(1) # i bottoni sostituiti si liberano a fine frame


func _dup_with_pv(st: Dictionary, pv: int) -> Dictionary:
	var d := st.duplicate(true)
	d["pendingAction"] = _priority(pv)
	d["sequenceNumber"] = pv
	return d


func test_hold_key_ctrl_shift_not_while_typing() -> void:
	var feed := _live(1)
	var settings := _settings()
	var r := _screen(feed, settings)
	var vp: SubViewport = r[0]
	var s: GameScreen = r[1]
	feed.push(_state(2, "1", "MAIN1"))
	await wait_process_frames(2)
	var ctl := s.decision_controller()
	vp.push_input(_key(KEY_SHIFT, true, true)) # Shift premuto con Ctrl tenuto
	assert_true(ctl.hold)
	vp.push_input(_key(KEY_CTRL, true, true)) # Ctrl premuto con Shift tenuto
	assert_false(ctl.hold)
	assert_eq(feed.yields.size(), 2)
	assert_false(DecisionController.is_hold_key(_key(KEY_SHIFT, false, true)), "Shift da solo no")
	assert_false(DecisionController.is_hold_key(_key(KEY_Z, true, true)))
	var field := s.chat().input_field()
	s.chat().set_open(true)
	field.grab_focus()
	await wait_process_frames(1)
	assert_true(field.has_focus())
	assert_false(ctl.handle_key(_key(KEY_SHIFT, true, true)), "niente HOLD mentre si scrive")
	assert_false(ctl.hold)
	assert_eq(feed.yields.size(), 2)


# --- tasti numerici ---------------------------------------------------------------------------

func _yes_no(pv := 60, options: Array = []) -> Dictionary:
	return {"type": "YES_NO", "message": "Draw a card?", "promptVersion": pv, "stringOptions": options}


func test_number_keys_on_yes_no() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	var ctl: DecisionController = r[1]
	feed.push(_state(2, "1", "MAIN1", 0, _yes_no()))
	var bar := ctl.decision_bar()
	assert_eq(KeyBadge.key_of(bar.button("Yes")), "1", "come il sito: Yes [1]")
	assert_eq(KeyBadge.key_of(bar.button("No")), "2")
	assert_true(ctl.handle_key(_key(KEY_2)))
	assert_eq(feed.sent, [GameActions.no()])
	assert_false(ctl.handle_key(_key(KEY_2)), "dopo l'invio i tasti non inviano più")
	assert_false(ctl.handle_key(_key(KEY_1)))
	assert_eq(feed.sent.size(), 1, "mai due invii")
	# Opzioni del server: nell'ordine, 1 alla prima.
	feed.push(_state(2, "1", "MAIN1", 0, _yes_no(61, ["Play first", "Draw first"])))
	assert_eq(KeyBadge.key_of(bar.button("Play first")), "1")
	assert_eq(KeyBadge.key_of(bar.button("Draw first")), "2")
	var kp := _key(KEY_KP_1)
	assert_true(ctl.handle_key(kp), "anche dal tastierino")
	assert_eq(feed.sent[-1], GameActions.yes("Play first"))
	assert_false(ctl.handle_key(_key(KEY_3)))


func test_number_keys_on_choices_and_modes() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	var ctl: DecisionController = r[1]
	feed.push(_state(2, "1", "MAIN1", 0, {"type": "CHOOSE_TYPE", "message": "Choose a creature type",
		"promptVersion": 70, "stringOptions": ["Elf", "Goblin", "Wizard"]}))
	var bar := ctl.decision_bar()
	assert_eq(KeyBadge.key_of(bar.button("Wizard")), "3")
	assert_false(ctl.handle_key(_key(KEY_4)), "nessuna quarta opzione")
	assert_true(ctl.handle_key(_key(KEY_3)))
	assert_eq(feed.sent, [GameActions.string_choice("CHOOSE_TYPE", "Wizard")])
	feed.push(_state(2, "1", "MAIN1", 0, {"type": "CHOOSE_MODE", "message": "Choose one", "promptVersion": 71,
		"min": 1, "max": 1, "modeOptions": [{"index": 0, "description": "Deal 2 damage"},
		{"index": 1, "description": "Gain 3 life"}]}))
	assert_eq(KeyBadge.key_of(bar.button("Gain 3 life")), "2")
	assert_true(ctl.handle_key(_key(KEY_2)), "il tasto sceglie il modo")
	assert_eq(bar.selected_modes(), [1])
	assert_eq(feed.sent.size(), 1, "scegliere un modo non invia: serve CONFIRM")
	assert_true(bar.press_primary())
	assert_eq(feed.sent[-1], GameActions.choose_modes([1]))
	# I colori sul sito hanno le lettere: niente numeri.
	feed.push(_state(2, "1", "MAIN1", 0, {"type": "CHOOSE_COLOR", "message": "Choose a color",
		"promptVersion": 72, "stringOptions": ["White", "Blue"]}))
	assert_eq(KeyBadge.key_of(bar.button("Blue")), "")
	assert_false(ctl.handle_key(_key(KEY_1)))


func test_number_keys_on_mulligan_and_not_while_typing() -> void:
	var feed := _live(1)
	var r := _screen(feed, _settings())
	var vp: SubViewport = r[0]
	var s: GameScreen = r[1]
	feed.push(_state(2, "1", "MAIN1", 7, {"type": "MULLIGAN", "message": "Keep this 7-card hand, or mulligan?",
		"promptVersion": 1, "stringOptions": ["Keep 7", "Mulligan"]}))
	await wait_process_frames(2)
	var ov := s.decision_controller().overlays
	assert_true(ov.is_open())
	assert_eq(KeyBadge.key_of(ov.button("Keep 7")), "1")
	assert_eq(KeyBadge.key_of(ov.button("Mulligan")), "2")
	var field := s.chat().input_field()
	s.chat().set_open(true)
	field.grab_focus()
	await wait_process_frames(1)
	vp.push_input(_key(KEY_2))
	assert_eq(feed.sent, [], "con la chat a fuoco il tasto è del campo di testo")
	assert_false(s.decision_controller().handle_key(_key(KEY_2)))
	field.release_focus()
	s.chat().set_open(false)
	await wait_process_frames(1)
	vp.push_input(_key(KEY_2))
	assert_eq(feed.sent, [GameActions.mulligan()])
	vp.push_input(_key(KEY_1))
	vp.push_input(_key(KEY_2))
	assert_eq(feed.sent.size(), 1, "un solo invio")


# --- YOUR MOVE --------------------------------------------------------------------------------

func test_your_move_badge() -> void:
	var feed := _live(1)
	var r := _setup(feed, _settings())
	var t: Table = r[0]
	var ctl: DecisionController = r[1]
	feed.push(_state(2, "0", "MAIN1"))
	await wait_process_frames(1)
	var badge := t.your_move_badge()
	assert_false(badge.visible, "nessuna richiesta")
	feed.push(_state(2, "1", "MAIN1", 0, _yes_no(80)))
	await wait_process_frames(1)
	assert_true(badge.is_visible_in_tree(), "il client aspetta la tua decisione")
	assert_eq((badge as Label).text, "YOUR MOVE")
	assert_true(t.hud_root("bottom").is_ancestor_of(badge), "sul ritratto locale (in basso)")
	assert_eq(((badge as Label).get_theme_stylebox("normal") as StyleBoxFlat).bg_color, Color("#e0a84a"))
	ctl.decision_bar().press_key(1)
	await wait_process_frames(1)
	assert_false(badge.visible, "risposta inviata: non si aspetta più")
	# Passaggio automatico: nessun "YOUR MOVE".
	ctl.toggle_auto_pass("end_turn")
	feed.push(_state(2, "1", "MAIN1", 0, _priority(81)))
	await wait_process_frames(1)
	assert_false(badge.visible)


func test_your_move_never_for_spectators() -> void:
	var feed := _live(-1)
	var r := _setup(feed, _settings())
	feed.push(_state(2, "1", "MAIN1", 0, _yes_no(90)))
	await wait_process_frames(1)
	assert_false((r[0] as Table).your_move_badge().visible)


# --- disposizione -----------------------------------------------------------------------------

func _check_cluster(sz: Vector2i, n_players: int, pending: Dictionary) -> void:
	var feed := _live(1 if n_players == 2 else 0)
	var r := _screen(feed, _settings(), sz)
	var s: GameScreen = r[1]
	var st := _state(n_players, "1", "MAIN1", 8, pending)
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
	var why := "%s, %d giocatori, %s" % [sz, n_players, pending.get("type")]
	var ap := t.auto_pass_panel()
	assert_true(ap.is_visible_in_tree(), why)
	var a := ap.get_global_rect()
	var win := Rect2(Vector2.ZERO, Vector2(sz))
	assert_true(win.encloses(a), "dentro la finestra %s: %s" % [why, a])
	var l := t.phase_ladder()
	assert_false(a.intersects(l.collapsed_global_rect()), "non copre la scala " + why)
	var bar := t.decision_anchor().get_child(0) as DecisionBar
	for part in ["Box/Prompt", "Box/Footer"]:
		var pr := (bar.get_node(part) as Control).get_global_rect()
		assert_false(a.intersects(pr), "non copre %s %s: %s / %s" % [part, why, a, pr])
	assert_almost_eq(a.end.y, (bar.get_node("Box/Footer") as Control).get_global_rect().end.y, 1.5,
		"in fondo allineato ai bottoni " + why)
	var stack_r := (t.stack_panel().get_parent() as Control).get_global_rect()
	assert_false(a.intersects(stack_r), "non copre la pila " + why)
	assert_false(a.intersects(t.game_log().get_global_rect()), "non copre il registro " + why)
	for v: CardView in t.hand_views(feed.local_seat):
		assert_false(a.intersects(v.global_bounds()), "non copre la mano %s: %s / %s" % [why, a, v.global_bounds()])
	var hv: CardView = t.hand_views(feed.local_seat)[7]
	hv.hovered.emit(hv.card.id, true)
	await wait_process_frames(30)
	for v: CardView in t.hand_views(feed.local_seat):
		assert_false(a.intersects(v.global_bounds()), "non copre la mano sollevata " + why)
	# YOUR MOVE dentro la finestra e fuori dal gruppo.
	var badge := t.your_move_badge()
	assert_true(badge.is_visible_in_tree(), why)
	assert_true(win.encloses(badge.get_global_rect()), why)
	assert_false(badge.get_global_rect().intersects(a), why)


func test_cluster_layout_1600() -> void:
	await _check_cluster(Vector2i(1600, 900), 2, _priority())
	await _check_cluster(Vector2i(1600, 900), 2, _yes_no(5, ["Play first", "Draw first"]))
	await _check_cluster(Vector2i(1600, 900), 4, _priority())


func test_cluster_layout_1280() -> void:
	await _check_cluster(Vector2i(1280, 720), 2, _priority())
	await _check_cluster(Vector2i(1280, 720), 2, _yes_no(5, ["Play first", "Draw first"]))
	await _check_cluster(Vector2i(1280, 720), 4, _priority())
