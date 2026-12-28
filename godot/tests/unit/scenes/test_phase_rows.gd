extends GutTest
## File delle fasi accanto ai ritratti (mockup-partita-fasi-f7): fila accesa del giocatore di
## turno con la pillola della fase corrente, stop di fase con un clic, sola lettura per spettatori
## e replay, file piccole nei riquadri a più giocatori, nessuna sovrapposizione con mano, chat e
## barra delle decisioni.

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


func _state(n := 2, active := "1", step := "COMBAT_DECLARE_ATTACKERS", hand_n := 0) -> Dictionary:
	var players: Array = []
	var hand: Array = []
	for i in hand_n:
		hand.append(_card(100 + i, "Bear", {"zone": "Hand"}))
	for i in n:
		players.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40,
			"handSize": hand.size() if i == 1 else 0, "hand": hand if i == 1 else [],
			"battlefield": [], "graveyard": [], "exile": []})
	return {"gameId": "g", "phase": step, "step": step, "turnNumber": 3, "sequenceNumber": 1,
		"activePlayerId": active, "players": players, "stack": [], "pendingAction": null}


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


# --- mappa delle fasi -------------------------------------------------------------------------

func test_step_mapping_and_keys() -> void:
	assert_eq(PhaseRow.LABELS.size(), 12)
	assert_eq(PhaseRow.KEYS.size(), 12)
	assert_eq(PhaseRow.step_index("UNTAP", "UNTAP"), 0)
	assert_eq(PhaseRow.step_index("BEGINNING", "UPKEEP"), 1)
	assert_eq(PhaseRow.step_index("DRAW", "DRAW"), 2)
	assert_eq(PhaseRow.step_index("MAIN1", "MAIN1"), 3)
	assert_eq(PhaseRow.step_index("BEGIN_COMBAT", "COMBAT_BEGIN"), 4)
	assert_eq(PhaseRow.step_index("DECLARE_ATTACKERS", "COMBAT_DECLARE_ATTACKERS"), 5)
	assert_eq(PhaseRow.step_index("DECLARE_BLOCKERS", "COMBAT_DECLARE_BLOCKERS"), 6)
	assert_eq(PhaseRow.step_index("COMBAT_FIRST_STRIKE_DAMAGE", "COMBAT_FIRST_STRIKE_DAMAGE"), 7)
	assert_eq(PhaseRow.step_index("COMBAT_DAMAGE", "COMBAT_DAMAGE"), 7)
	assert_eq(PhaseRow.step_index("END_COMBAT", "COMBAT_END"), 8)
	assert_eq(PhaseRow.step_index("MAIN2", "MAIN2"), 9)
	assert_eq(PhaseRow.step_index("END_STEP", "END_OF_TURN"), 10)
	assert_eq(PhaseRow.step_index("CLEANUP", "CLEANUP"), 11)
	assert_eq(PhaseRow.step_index("UNKNOWN", "UNKNOWN"), -1)
	assert_eq(PhaseRow.KEYS[5], "DECLARE_ATTACKERS")
	assert_eq(PhaseRow.KEYS[10], "END_STEP")
	assert_false(PhaseRow.stoppable(0), "Untap non si ferma (modello del sito)")
	assert_true(PhaseRow.stoppable(11))


# --- fila accesa e pillola --------------------------------------------------------------------

func test_active_row_lit_with_current_phase_pill() -> void:
	var feed := FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	var t := _table(feed)
	feed.push(_state(2, "1"))
	await wait_process_frames(2)
	var me := t.phase_row(1)
	var opp := t.phase_row(0)
	assert_not_null(me)
	assert_not_null(opp)
	assert_ne(me, opp)
	assert_true(me.lit)
	assert_eq(me.current, 5)
	assert_eq(me.modulate.a, 1.0)
	assert_gt(me.cell_rect(5).size.x, me.cell_rect(4).size.x * 2.0, "la fase corrente è una pillola larga")
	assert_false(opp.lit)
	assert_eq(opp.current, -1, "l'altra fila non mostra la fase")
	assert_almost_eq(opp.modulate.a, 0.75, 0.01)
	feed.push(_state(2, "0", "MAIN2"))
	await wait_process_frames(1)
	assert_false(me.lit)
	assert_eq(me.current, -1)
	assert_true(opp.lit)
	assert_eq(opp.current, 9)


func test_replay_follows_the_step() -> void:
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))
	var t := _table(feed)
	while feed.current_position()["frame_index"] < 545:
		var before: int = feed.current_position()["frame_index"]
		feed.step(1)
		if feed.current_position()["frame_index"] == before:
			break
	var lit: Array = []
	for seat in 2:
		if t.phase_row(seat).lit:
			lit.append(t.phase_row(seat).current)
	assert_eq(lit, [6], "una sola fila accesa, sui bloccanti")


func test_right_column_has_no_phases() -> void:
	var feed := FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	var t := _table(feed)
	feed.push(_state())
	assert_null(t.get_node_or_null("Phases"), "niente più colonna delle fasi a destra")
	assert_eq(t.find_children("*", "PhaseStrip", true, false).size(), 0)


# --- stop di fase -----------------------------------------------------------------------------

func test_click_toggles_stop_sends_once_and_persists() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.push(_state(2, "1"))
	assert_eq(feed.stops.size(), 1, "invio iniziale come prima")
	var me := t.phase_row(1)
	var opp := t.phase_row(0)
	assert_true(me.editable)
	assert_true(opp.editable)
	assert_true(me.stops.has("MAIN1"), "i puntini seguono le impostazioni")
	assert_eq(opp.stops, ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	# Clic vero sull'icona di Main 1 della propria fila: toglie lo stop.
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = me.cell_rect(3).get_center()
	me._gui_input(ev)
	assert_eq(feed.stops.size(), 2, "un invio per clic")
	assert_eq(feed.stops[1][0], ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_eq(feed.stops[1][1], ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	assert_eq(settings.over["gameplay.stops_my_turn"], ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_false(me.stops.has("MAIN1"))
	# Fila dell'avversario: aggiunge Upkeep a phaseStopsOppTurn, in ordine di turno.
	opp.click(1)
	assert_eq(feed.stops.size(), 3)
	assert_eq(feed.stops[2][1], ["UPKEEP", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	assert_eq(feed.stops[2][0], feed.stops[1][0], "la propria lista non cambia")
	assert_eq(settings.over["gameplay.stops_opp_turn"], ["UPKEEP", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	assert_true(opp.stops.has("UPKEEP"))
	assert_eq(settings.writes.size(), 2)
	# Untap non si ferma: nessun invio.
	me.click(0)
	assert_eq(feed.stops.size(), 3)
	# Il clic rimette lo stop.
	me.click(3)
	assert_eq(feed.stops[3][0], ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	# Nessuna azione di gioco (niente promptVersion): solo set_phase_stops.
	assert_eq(feed.sent, [])


func test_new_game_resends_edited_stops() -> void:
	var feed := _live(1)
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.push(_state(2, "1"))
	t.phase_row(1).click(10)
	feed.event_received.emit({"type": "GAME_OUTCOME", "gameId": "g", "playerIndex": "0"})
	feed.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(feed.stops.size(), 3)
	assert_eq(feed.stops[2][0], ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2"],
		"la gara nuova riparte dagli stop modificati")


func test_tooltips() -> void:
	var feed := _live(1)
	var t := _table(feed)
	_controller(feed, t, _settings())
	feed.push(_state(2, "1"))
	var me := t.phase_row(1)
	assert_eq(me.tooltip_for(5), "Attackers\nClick to remove stop")
	assert_eq(me.tooltip_for(1), "Upkeep\nClick to stop here")
	assert_eq(me._get_tooltip(me.cell_rect(2).get_center()), "Draw\nClick to stop here")


func test_spectator_rows_are_read_only() -> void:
	var feed := _live(-1)
	var t := _table(feed)
	_controller(feed, t, _settings())
	feed.push(_state(2, "1"))
	for seat in 2:
		var row := t.phase_row(seat)
		assert_false(row.editable)
		assert_eq(row.stops, [], "nessuno stop da mostrare")
		row.click(3)
		assert_eq(row.tooltip_for(3), "Main 1", "solo il nome")
	assert_eq(feed.stops, [])


func test_replay_rows_are_read_only() -> void:
	var feed := ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_file(FIXTURE))
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.step(5)
	for seat in 2:
		var row := t.phase_row(seat)
		assert_false(row.editable)
		row.click(3)
	assert_eq(settings.writes, [])


# --- più giocatori ----------------------------------------------------------------------------

func test_multiplayer_opponent_rows_share_opp_stops() -> void:
	var feed := _live(0)
	var t := _table(feed)
	var settings := _settings()
	_controller(feed, t, settings)
	feed.push(_state(4, "2"))
	await wait_process_frames(2)
	var rows: Array = []
	for seat in [1, 2, 3]:
		var row := t.phase_row(seat)
		assert_not_null(row)
		assert_true(row.compact, "fila piccola nel riquadro")
		assert_true(t.opponent_panel(seat).is_ancestor_of(row))
		assert_true(row.editable)
		rows.append(row)
	assert_true(rows[1].lit, "fila accesa dell'avversario di turno")
	assert_eq(rows[1].current, 5)
	assert_false(rows[0].lit)
	assert_false(t.phase_row(0).lit)
	assert_string_contains(rows[0].tooltip_for(3), "Stops apply to all opponents' turns")
	rows[2].click(1)
	assert_eq(feed.stops[-1][1], ["UPKEEP", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"])
	for row in rows:
		assert_true(row.stops.has("UPKEEP"), "un'unica lista per tutti gli avversari")
	assert_false(t.phase_row(0).stops.has("UPKEEP"))
	# La fila piccola sta dentro il riquadro.
	for seat in [1, 2, 3]:
		var pr := t.opponent_panel(seat).get_global_rect()
		var rr := t.phase_row(seat).global_row_rect()
		assert_true(pr.grow(1.0).encloses(rr), "fila dentro il riquadro %d: %s in %s" % [seat, rr, pr])


# --- disposizione -----------------------------------------------------------------------------

func _hand_rects(t: Table, seat: int) -> Array:
	var out: Array = []
	for v in t.hand_views(seat):
		out.append(v.global_bounds())
	return out


func _check_layout(sz: Vector2i, n_players: int) -> void:
	var vp := _viewport(sz)
	var s: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s.catalog = cat
	s.match_id = "m"
	vp.add_child(s)
	var feed := _live(1 if n_players == 2 else 0)
	s.open_feed(feed)
	var st := _state(n_players, "1", "COMBAT_DECLARE_ATTACKERS", 8)
	if n_players > 2:
		st["players"][0]["hand"] = st["players"][1]["hand"]
		st["players"][0]["handSize"] = 8
		st["players"][1]["hand"] = []
		st["activePlayerId"] = "0"
	st["pendingAction"] = {"type": "DECLARE_ATTACKERS", "message": "Declare attackers", "promptVersion": 3,
		"cardOptions": []}
	feed.push(st)
	await wait_process_frames(4)
	var t := s.table()
	var me := t.phase_row(feed.local_seat)
	var why := "%s, %d giocatori" % [sz, n_players]
	assert_true(me.is_visible_in_tree(), why)
	var row := me.global_row_rect()
	var hud := t.hud_root("bottom").get_global_rect()
	assert_lte(row.end.y, hud.position.y, "fila sopra il ritratto " + why)
	assert_lt(hud.position.y - row.end.y, 20.0, "vicina al ritratto " + why)
	assert_gte(row.position.x, 0.0, why)
	var chat := s.chat().get_global_rect()
	assert_false(row.intersects(chat), "non copre la chat %s: %s / %s" % [why, row, chat])
	for c in t.decision_anchor().get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			assert_false(row.intersects((c as Control).get_global_rect()), "non copre la barra " + why)
	var cards := _hand_rects(t, feed.local_seat)
	assert_eq(cards.size(), 8, why)
	for r: Rect2 in cards:
		assert_false(row.intersects(r), "non copre la mano %s: %s / %s" % [why, row, r])
	# Mano con una carta sollevata.
	var hv: CardView = t.hand_views(feed.local_seat)[0]
	hv.hovered.emit(hv.card.id, true)
	await wait_process_frames(30)
	for r: Rect2 in _hand_rects(t, feed.local_seat):
		assert_false(row.intersects(r), "non copre la mano sollevata %s: %s / %s" % [why, row, r])
	if n_players == 2:
		var opp := t.phase_row(0).global_row_rect()
		var ohud := t.hud_root("top").get_global_rect()
		assert_gte(opp.position.y, ohud.end.y, "fila avversaria sotto il ritratto " + why)
		assert_lt(opp.position.y - ohud.end.y, 20.0, why)
		assert_false(opp.intersects(chat), why)


func test_rows_clear_hand_chat_bar_1600() -> void:
	await _check_layout(Vector2i(1600, 900), 2)


func test_rows_clear_hand_chat_bar_1280() -> void:
	await _check_layout(Vector2i(1280, 720), 2)


func test_rows_clear_hand_chat_bar_4p() -> void:
	await _check_layout(Vector2i(1600, 900), 4)
	await _check_layout(Vector2i(1280, 720), 4)
