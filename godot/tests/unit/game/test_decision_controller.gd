extends GutTest
## DecisionController: decisioni sul tavolo, barra base e tasti. Le richieste PRIORITY,
## DECLARE_ATTACKERS e CHOOSE_TARGETS sono copie (ridotte) di quelle registrate nel replay
## `replay_pauper_1.esreplay`; DECLARE_BLOCKERS e PAY_MANA sono sintetiche (il replay non le ha).

const SettingsScript := preload("res://src/services/settings.gd")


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


## Feed finto: registra le azioni inviate; lo stato e la richiesta si spingono a mano.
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
	func reject(msg: String) -> void:
		can_act = true
		action_rejected.emit(msg)


## Feed dal vivo finto: ha set_phase_stops come MatchService.
class FakeLiveFeed:
	extends FakeFeed
	var stops: Array = []
	func set_phase_stops(my_turn: Array, opp_turn: Array, _apu: Dictionary = {"mode": "none"}) -> void:
		stops.append([my_turn, opp_turn])


class FakeSettings:
	extends Node
	var over: Dictionary = {}
	func get_value(section: String, key: String) -> Variant:
		var k := section + "." + key
		if over.has(k):
			return over[k]
		return SettingsScript.DEFAULTS.get(section, {}).get(key)


var cat: FakeCatalog
var table: Table
var feed: FakeFeed
var ctl: DecisionController
var settings: FakeSettings


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)
	table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	add_child_autofree(table)
	feed = FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	table.set_feed(feed)
	settings = FakeSettings.new()
	add_child_autofree(settings)
	ctl = DecisionController.new()
	ctl.settings = settings
	add_child_autofree(ctl)
	ctl.bind(feed, table)


# --- dati ---------------------------------------------------------------------------------------

func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false, "zone": "Battlefield"}
	d.merge(extra, true)
	return d


func _state(bf0: Array, bf1: Array, hand1: Array, pending: Variant, extra := {}) -> Dictionary:
	var d := {
		"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"activePlayerId": "1", "priorityPlayerId": "1",
		"players": [
			{"id": "0", "name": "Player A", "life": 20, "librarySize": 40, "handSize": 0,
				"hand": [], "battlefield": bf0, "graveyard": [], "exile": []},
			{"id": "1", "name": "Player B", "life": 18, "librarySize": 41, "handSize": hand1.size(),
				"hand": hand1, "battlefield": bf1, "graveyard": [], "exile": []},
		],
		"stack": [], "pendingAction": pending,
	}
	d.merge(extra, true)
	return d


## PRIORITY del replay (promptVersion 88): Nyxborn Hydra in mano con due modi di lancio.
func _priority_prompt(can_undo := false) -> Dictionary:
	var p := {"type": "PRIORITY", "message": "Choose a spell or ability to play, or pass priority",
		"cardOptions": [
			{"id": 117, "name": "Nyxborn Hydra", "zone": "Hand", "types": ["Enchantment", "Creature"],
				"playableAbilities": [
					{"index": 0, "description": "Nyxborn Hydra - Creature 0 / 1 (X=0)", "cost": "{X}{G}"},
					{"index": 1, "description": "Bestow {X}{G}{G}", "cost": "{X}{G}{G}"}]},
			{"id": 98, "name": "Quirion Ranger", "zone": "Battlefield", "types": ["Creature"]},
		], "min": 0, "max": 0, "promptVersion": 88}
	if can_undo:
		p["canUndo"] = true
	return p


func _priority_state(can_undo := false) -> Dictionary:
	return _state([], [_card(98, "Quirion Ranger")],
		[_card(117, "Nyxborn Hydra", {"zone": "Hand", "types": ["Enchantment", "Creature"]})],
		_priority_prompt(can_undo))


## DECLARE_ATTACKERS del replay (promptVersion 180).
func _attackers_state() -> Dictionary:
	var p := {"type": "DECLARE_ATTACKERS", "message": "Declare attackers", "cardOptions": [
			{"id": 98, "name": "Quirion Ranger", "zone": "Battlefield", "types": ["Creature"]},
			{"id": 91, "name": "Timberwatch Elf", "zone": "Battlefield", "types": ["Creature"]}],
		"min": 0, "max": 2, "contextType": "combat", "promptVersion": 180}
	return _state([], [_card(98, "Quirion Ranger"), _card(91, "Timberwatch Elf")], [], p,
		{"phase": "COMBAT_DECLARE_ATTACKERS", "step": "COMBAT_DECLARE_ATTACKERS"})


## DECLARE_BLOCKERS sintetica: due attaccanti avversari, due potenziali bloccanti.
func _blockers_state(max_assign: Variant = null, pv := 50, tapped := false) -> Dictionary:
	var p := {"type": "DECLARE_BLOCKERS", "message": "Declare blockers", "cardOptions": [
			{"id": 10, "name": "Generous Ent", "zone": "Battlefield", "types": ["Creature"]},
			{"id": 11, "name": "Avenging Hunter", "zone": "Battlefield", "types": ["Creature"]}],
		"min": 0, "max": 2, "contextType": "combat", "promptVersion": pv}
	if max_assign != null:
		p["blockerMaxAssignments"] = {"10": max_assign, "11": max_assign}
	return _state(
		[_card(20, "Chittering Rats", {"isAttacking": true, "tapped": tapped}),
			_card(21, "Troll of Khazad-dum", {"isAttacking": true, "tapped": tapped})],
		[_card(10, "Generous Ent"), _card(11, "Avenging Hunter"), _card(12, "Llanowar Elves")],
		[], p, {"activePlayerId": "0", "phase": "COMBAT_DECLARE_BLOCKERS",
			"step": "COMBAT_DECLARE_BLOCKERS"})


## CHOOSE_TARGETS del replay (promptVersion 373, Masked Vandal), con min/max modificabili.
func _targets_state(mn := 1, mx := 1) -> Dictionary:
	var p := {"type": "CHOOSE_TARGETS",
		"message": "Choose target artifact or enchantment an opponent controls.",
		"cardOptions": [
			{"id": 26, "name": "Baleful Strix", "zone": "Battlefield", "types": ["Artifact", "Creature"]},
			{"id": 27, "name": "Baleful Strix", "zone": "Battlefield", "types": ["Artifact", "Creature"]},
			{"id": 28, "name": "Ancient Den", "zone": "Battlefield", "types": ["Artifact", "Land"]}],
		"min": mn, "max": mx, "sourceCardName": "Masked Vandal", "sourceCardId": 102,
		"mandatory": mn > 0, "promptVersion": 373}
	return _state([_card(26, "Baleful Strix"), _card(27, "Baleful Strix"),
			_card(28, "Ancient Den", {"types": ["Artifact", "Land"]})],
		[_card(102, "Masked Vandal")], [], p)


func _pay_state(cancel_is_decline := false, pv := 61) -> Dictionary:
	var p := {"type": "PAY_MANA", "message": "Pay {1}{G}", "cardOptions": [
			{"id": 1, "name": "Forest", "zone": "Battlefield", "types": ["Land"]}],
		"min": 0, "max": 0, "contextType": "mana_payment", "cancellable": true,
		"promptVersion": pv}
	if cancel_is_decline:
		p["cancelIsDecline"] = true
	return _state([], [_card(1, "Forest", {"types": ["Land"]}), _card(2, "Forest", {"types": ["Land"]})],
		[], p)


func _key(keycode: Key, ctrl := false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	ev.ctrl_pressed = ctrl
	return ev


func _click(id: int, button := MOUSE_BUTTON_LEFT) -> void:
	table.card_clicked.emit(id, button)


func _bar() -> DecisionBar:
	return ctl.decision_bar()


# --- test ---------------------------------------------------------------------------------------

func test_priority_click_plays_card() -> void:
	feed.push(_priority_state())
	assert_eq(table.view_for(98).highlight, "playable", "abilità sul campo evidenziata")
	_click(98)
	assert_eq(feed.sent, [GameActions.play_card(98)])
	_click(98)
	assert_eq(feed.sent.size(), 1, "una sola azione per richiesta")


## Risposta persa con la connessione: MatchService riapre la stessa richiesta (prompt_changed con
## lo stesso promptVersion, `prompt_reopened` e can_act di nuovo vero) e la richiesta torna attiva.
## Senza riapertura resta bloccata: niente doppi invii.
func test_reannounced_prompt_after_lost_action_is_active_again() -> void:
	feed.push(_priority_state())
	_click(98)
	assert_eq(feed.sent.size(), 1)
	feed.can_act = true
	_click(98)
	assert_eq(feed.sent.size(), 1, "senza riannuncio la richiesta resta già risposta")
	feed.prompt = GameState.from_dict(_priority_state()).pending_action
	feed.prompt_changed.emit(feed.prompt)
	_click(98)
	assert_eq(feed.sent.size(), 1, "prompt_changed con la stessa richiesta non basta")
	feed.prompt_reopened = true
	feed.prompt_changed.emit(feed.prompt)
	feed.prompt_reopened = false
	_click(98)
	assert_eq(feed.sent, [GameActions.play_card(98), GameActions.play_card(98)], "nuovo clic, nuovo invio")


func test_priority_multi_ability_menu() -> void:
	feed.push(_priority_state())
	_click(117)
	assert_eq(feed.sent, [], "nessun invio prima della scelta")
	var menu := ctl.ability_menu()
	assert_not_null(menu)
	assert_true(menu.visible)
	assert_eq(menu.entries().size(), 2)
	assert_string_contains(menu.entries()[1], "Bestow")
	menu.choose(1)
	assert_eq(feed.sent, [GameActions.play_card(117, 1)])
	assert_false(menu.visible)


func test_pass_with_space() -> void:
	feed.push(_priority_state())
	var pass_btn := _bar().button("NEXT")
	assert_not_null(pass_btn)
	assert_true(ctl.handle_key(_key(KEY_SPACE)))
	assert_eq(feed.sent, [GameActions.pass_priority()])
	assert_true(pass_btn.disabled, "controlli disattivati dopo l'invio")


func test_undo_with_ctrl_z_only_if_can_undo() -> void:
	feed.push(_priority_state(false))
	ctl.handle_key(_key(KEY_Z, true))
	assert_eq(feed.sent, [])
	feed.push(_priority_state(true))
	feed.prompt_changed.emit(feed.prompt)
	ctl.handle_key(_key(KEY_Z, true))
	assert_eq(feed.sent, [GameActions.undo()])


func test_keys_from_settings() -> void:
	settings.over["keys.pass"] = "Enter"
	feed.push(_priority_state())
	assert_false(ctl.handle_key(_key(KEY_SPACE)))
	assert_eq(feed.sent, [])
	ctl.handle_key(_key(KEY_ENTER))
	assert_eq(feed.sent, [GameActions.pass_priority()])


func test_attackers_toggle_and_confirm() -> void:
	feed.push(_attackers_state())
	_click(98)
	_click(91)
	_click(91) # deseleziona
	assert_eq(ctl.attack_selection(), [98])
	assert_eq(table.view_for(98).highlight, "attacking")
	assert_eq(table.view_for(91).highlight, "playable")
	assert_eq(ctl.arrows().size(), 1, "una freccia verso il difensore")
	assert_string_contains(_bar().message_text(), "1")
	_bar().button("ATTACK").pressed.emit()
	assert_eq(feed.sent, [GameActions.declare_attackers([98])])


func test_no_attack_sends_empty_list() -> void:
	feed.push(_attackers_state())
	_bar().button("No attack").pressed.emit()
	assert_eq(feed.sent, [GameActions.declare_attackers([])])


func test_confirm_empty_attack_asks_first() -> void:
	settings.over["gameplay.confirm_empty_attack"] = true
	feed.push(_attackers_state())
	_bar().button("No attack").pressed.emit()
	assert_eq(feed.sent, [], "chiede conferma")
	_bar().button("Confirm").pressed.emit()
	assert_eq(feed.sent, [GameActions.declare_attackers([])])


func test_alpha_strike() -> void:
	feed.push(_attackers_state())
	assert_true(ctl.handle_key(_key(KEY_A)))
	assert_eq(ctl.attack_selection(), [98, 91])
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent, [GameActions.declare_attackers([98, 91])])


func test_blockers_map() -> void:
	feed.push(_blockers_state())
	assert_eq(table.view_for(10).highlight, "playable")
	assert_eq(table.view_for(12).highlight, "", "non è tra le opzioni")
	_click(10)
	assert_eq(table.view_for(10).highlight, "selected")
	_click(20)
	_click(11)
	_click(21)
	# Un secondo attaccante senza blockerMaxAssignments sostituisce il primo.
	_click(10)
	_click(21)
	assert_eq(ctl.block_map(), {10: [21], 11: [21]})
	assert_eq(table.view_for(10).highlight, "blocking")
	assert_eq(ctl.arrows().size(), 2)
	# Clic destro sul bloccante annulla la sua assegnazione.
	_click(11, MOUSE_BUTTON_RIGHT)
	assert_eq(ctl.block_map(), {10: [21]})
	# Clic su una carta non bloccante o non attaccante: ignorato.
	_click(12)
	_click(20)
	assert_eq(ctl.block_map(), {10: [21]})
	_bar().button("CONFIRM").pressed.emit()
	assert_eq(feed.sent, [GameActions.declare_blockers({10: 21})])
	assert_false(feed.sent[0].has("blockerAssignments"), "senza blockerMaxAssignments niente assegnazioni")


func test_blockers_by_drag() -> void:
	feed.push(_blockers_state())
	await wait_physics_frames(2)
	table.card_drag_started.emit(10)
	var target := table.view_for(20).get_global_rect().get_center()
	assert_true(ctl.drop_at(target))
	assert_eq(ctl.block_map(), {10: [20]})


func test_blockers_multi_assignment_respects_max() -> void:
	feed.push(_blockers_state(2))
	_click(10)
	_click(20)
	_click(10)
	_click(21)
	assert_eq(ctl.block_map(), {10: [20, 21]}, "fino a blockerMaxAssignments attaccanti")
	_click(10)
	_click(20) # già assegnato: lo toglie
	assert_eq(ctl.block_map(), {10: [21]})
	_click(10)
	_click(20)
	feed.push(_blockers_state(1, 51))
	_click(11)
	_click(20)
	_click(11)
	_click(21)
	assert_eq(ctl.block_map()[11], [21], "con massimo 1 il nuovo sostituisce")
	feed.push(_blockers_state(2, 52))
	_bar().button("CONFIRM").pressed.emit()
	assert_eq(feed.sent, [GameActions.declare_blockers({}, {})],
		"con blockerMaxAssignments si invia blockerAssignments anche vuoto")


func test_blockers_multi_assignment_payload() -> void:
	feed.push(_blockers_state(2))
	_click(10)
	_click(20)
	_click(10)
	_click(21)
	_click(10)
	_click(20) # toglie
	_click(10)
	_click(20) # rimette
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent, [GameActions.declare_blockers({10: 21}, {10: [21, 20]})])


func test_targets_min_max() -> void:
	feed.push(_targets_state(1, 2))
	assert_eq(table.view_for(26).highlight, "target")
	assert_eq(table.view_for(102).highlight, "", "non bersagliabile")
	var ok := _bar().button("CONFIRM")
	assert_true(ok.disabled, "sotto il minimo")
	assert_null(_bar().button("Decline"), "obbligatoria: niente rinuncia")
	_click(26)
	assert_false(ok.disabled)
	_click(27)
	_click(28) # oltre il massimo: ignorato
	assert_eq(ctl.target_selection(), [26, 27])
	assert_eq(table.view_for(27).highlight, "selected")
	ok.pressed.emit()
	assert_eq(feed.sent, [GameActions.choose_targets([26, 27])])


func test_targets_optional_decline() -> void:
	feed.push(_targets_state(0, 1))
	_click(26)
	_click(27) # massimo 1: sostituisce
	assert_eq(ctl.target_selection(), [27])
	_bar().button("Decline").pressed.emit()
	assert_eq(feed.sent, [GameActions.no()], "come il sito: NO")


func test_targets_off_board_not_handled_on_table() -> void:
	# Land Grant (promptVersion del replay): carte dal grimorio, non sul campo.
	var p := {"type": "CHOOSE_TARGETS", "message": "Select a card from your library",
		"cardOptions": [{"id": 123, "name": "Forest", "zone": "Library", "types": ["Land"]}],
		"min": 0, "max": 1, "sourceCardName": "Land Grant", "promptVersion": 90}
	feed.push(_state([], [], [], p))
	assert_eq(ctl.family(feed.prompt), "overlay")
	_click(123)
	assert_eq(feed.sent, [])


func test_family_routing() -> void:
	feed.push(_priority_state())
	assert_eq(ctl.family(feed.prompt), "board")
	feed.push(_targets_state())
	assert_eq(ctl.family(feed.prompt), "board")
	var yn := PendingAction.from_dict({"type": "YES_NO", "message": "?", "promptVersion": 1})
	assert_eq(ctl.family(yn), "bar")
	var arr := PendingAction.from_dict({"type": "ARRANGE_CARDS", "message": "?", "promptVersion": 1})
	assert_eq(ctl.family(arr), "overlay")


func test_bar_prompt_single_send_and_reject() -> void:
	feed.push(_state([], [], [], {"type": "YES_NO", "message": "Play or draw?",
		"stringOptions": ["Play first", "Draw first"], "promptVersion": 9}))
	var b := _bar().button("Play first")
	assert_not_null(b)
	b.pressed.emit()
	assert_eq(feed.sent, [{"type": "YES", "stringValue": "Play first"}])
	assert_true(b.disabled)
	_bar().button("Draw first").pressed.emit()
	assert_eq(feed.sent.size(), 1, "un solo invio")
	feed.reject("Non consentito")
	assert_false(b.disabled)
	assert_string_contains(_bar().note_text(), "Non consentito")


func test_rejected_reenables() -> void:
	feed.push(_attackers_state())
	_click(98)
	var attack := _bar().button("ATTACK")
	attack.pressed.emit()
	assert_eq(feed.sent.size(), 1)
	assert_true(attack.disabled)
	feed.reject("Attacco non valido")
	assert_false(attack.disabled, "decisione riattivata")
	assert_string_contains(_bar().note_text(), "Attacco non valido")
	assert_eq(ctl.attack_selection(), [98], "la selezione resta")
	assert_eq(feed.sent.size(), 1, "nessun reinvio automatico")
	attack.pressed.emit()
	assert_eq(feed.sent.size(), 2)


func test_pay_mana_auto() -> void:
	feed.push(_pay_state())
	assert_eq(table.view_for(1).highlight, "playable")
	_bar().button("Auto Pay").pressed.emit()
	assert_eq(feed.sent, [GameActions.auto_pay()])


func test_pay_mana_tap_and_cancel() -> void:
	feed.push(_pay_state())
	_click(2) # non tra le opzioni
	_click(1)
	assert_eq(feed.sent, [GameActions.tap_mana(1)])
	feed.push(_pay_state(true, 62))
	assert_null(_bar().button("Cancel"))
	_bar().button("Don't Pay").pressed.emit()
	assert_eq(feed.sent[1], GameActions.cancel(), "cancelIsDecline: CANCEL come il sito, cambia solo l'etichetta")


func test_pay_mana_auto_disabled_without_can_auto_pay() -> void:
	var d := _pay_state()
	d["pendingAction"]["canAutoPay"] = false
	feed.push(d)
	assert_true(_bar().button("Auto Pay").disabled)
	feed.push(_pay_state(false, 70))
	assert_false(_bar().button("Auto Pay").disabled)


func test_auto_pass_until_end_turn() -> void:
	feed.push(_priority_state())
	ctl.handle_key(_key(KEY_E))
	assert_eq(ctl.auto_pass_until, "end_turn")
	assert_eq(feed.sent, [GameActions.pass_priority()], "passa subito")
	var s := _priority_state()
	s["step"] = "COMBAT_BEGIN"
	s["pendingAction"]["promptVersion"] = 89
	feed.push(s)
	assert_eq(feed.sent.size(), 2, "passa da solo")
	s = _priority_state()
	s["phase"] = "END_STEP"
	s["step"] = "END_OF_TURN"
	s["pendingAction"]["promptVersion"] = 90
	feed.push(s)
	assert_eq(feed.sent.size(), 2, "fine turno: si ferma")
	assert_eq(ctl.auto_pass_until, "")


func test_yield_to_stack() -> void:
	var s0 := _priority_state()
	s0["pendingAction"]["promptVersion"] = 86
	feed.push(s0)
	ctl.handle_key(_key(KEY_F3))
	assert_eq(feed.sent, [], "pila vuota: niente da cedere ancora")
	assert_true(ctl.yield_stack)
	var s := _priority_state()
	s["stack"] = [{"sourceCard": {"id": 500, "name": "Lightning Bolt", "controllerId": "0"}}]
	feed.push(s)
	assert_eq(feed.sent, [GameActions.pass_priority()], "pila dell'avversario: passa")
	s = _priority_state()
	s["pendingAction"]["promptVersion"] = 91
	feed.push(s)
	assert_eq(feed.sent.size(), 1, "pila vuota: si ferma")
	assert_false(ctl.yield_stack, "F3 vale per una sola pila")


func test_phase_stops_sent_once_on_live() -> void:
	var live := FakeLiveFeed.new()
	live.local_seat = 1
	add_child_autofree(live)
	settings.over["gameplay.stops_opp_turn"] = ["END_STEP"]
	ctl.bind(live, table)
	live.push(_priority_state())
	live.push(_attackers_state())
	assert_eq(live.stops.size(), 1)
	assert_eq(live.stops[0][0], ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"])
	assert_eq(live.stops[0][1], ["END_STEP"])


## Bo3: il gameId resta lo stesso in tutte le gare (dal vivo, Task 18). Gli stop si rimandano a
## ogni GAME_STARTED di una gara nuova, senza doppioni all'inizio della prima.
func test_phase_stops_resent_each_game_of_bo3() -> void:
	var live := FakeLiveFeed.new()
	live.local_seat = 1
	add_child_autofree(live)
	ctl.bind(live, table)
	var g1 := _priority_state()
	g1["matchScore"] = {"gameNumber": 1, "gamesPlayed": 0, "gamesPerMatch": 3, "isMatchOver": false}
	live.push(g1)
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 4})
	assert_eq(live.stops.size(), 1, "gara 1: primo stato e GAME_STARTED, un solo invio")
	live.event_received.emit({"type": "GAME_OUTCOME", "gameId": "g", "playerIndex": "0"})
	var g2 := _priority_state()
	g2["matchScore"] = {"gameNumber": 2, "gamesPlayed": 1, "gamesPerMatch": 3, "isMatchOver": false}
	live.push(g2)
	assert_eq(live.stops.size(), 1, "lo stato della gara 2 da solo non basta")
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(live.stops.size(), 2, "gara 2: stop rimandati")
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(live.stops.size(), 2, "stessa gara: nessun doppione")
	# GAME_OUTCOME perso (es. riconnessione): basta il numero di gara cambiato.
	var g3 := _priority_state()
	g3["matchScore"] = {"gameNumber": 3, "gamesPlayed": 2, "gamesPerMatch": 3, "isMatchOver": false}
	live.push(g3)
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(live.stops.size(), 3, "gara 3: stop rimandati")


## Gara nuova senza GAME_OUTCOME e con lo stesso gameNumber (assente nello stato): basta
## `matchScore.gamesPlayed` cresciuto rispetto all'ultimo invio.
func test_new_game_detected_by_games_played_without_outcome() -> void:
	var live := FakeLiveFeed.new()
	live.local_seat = 1
	add_child_autofree(live)
	ctl.bind(live, table)
	var g1 := _priority_state()
	g1["matchScore"] = {"gamesPlayed": 0, "gamesPerMatch": 3, "isMatchOver": false}
	live.push(g1)
	assert_eq(live.stops.size(), 1)
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 4})
	assert_eq(live.stops.size(), 1, "stessa gara")
	var g2 := _priority_state()
	g2["matchScore"] = {"gamesPlayed": 1, "gamesPerMatch": 3, "isMatchOver": false}
	live.push(g2)
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(live.stops.size(), 2, "gamesPlayed cresciuto: gara nuova")
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 3})
	assert_eq(live.stops.size(), 2, "nessun doppione")


func test_phase_stops_on_game_started_before_any_state() -> void:
	var live := FakeLiveFeed.new()
	live.local_seat = 1
	add_child_autofree(live)
	ctl.bind(live, table)
	live.event_received.emit({"type": "GAME_STARTED", "gameId": "g", "sequenceNumber": 4})
	assert_eq(live.stops.size(), 1)
	live.push(_priority_state())
	assert_eq(live.stops.size(), 1, "il primo stato non li rimanda")


func test_spectator_shows_nothing() -> void:
	feed.local_seat = -1
	feed.push(_priority_state())
	_click(98)
	assert_false(_bar().visible)
	assert_eq(feed.sent, [])


func test_blockers_drag_onto_tapped_attacker() -> void:
	feed.push(_blockers_state(null, 50, true))
	await wait_physics_frames(3)
	var rats := table.view_for(20)
	assert_true(rats.tapped)
	assert_eq(table.card_at(rats.global_center()), 20, "hit-test con la rotazione")
	table.card_drag_started.emit(10)
	assert_true(ctl.drop_at(rats.global_center()))
	assert_eq(ctl.block_map(), {10: [20]})


func test_arrow_ends_on_tapped_card() -> void:
	feed.push(_blockers_state(null, 50, true))
	await wait_physics_frames(3)
	_click(10)
	_click(20)
	var ends := ctl.arrow_endpoints(0)
	assert_eq(ends.size(), 2)
	var rats := table.view_for(20)
	assert_almost_eq(ends[1].x, rats.global_center().x, 1.0, "la freccia arriva al centro della carta tappata")
	assert_true(rats.global_bounds().grow(1.0).has_point(ends[1]), "e finisce sulla carta visibile")
	var ent := table.view_for(10)
	assert_almost_eq(ends[0].x, ent.global_center().x, 1.0)


func test_same_prompt_version_keeps_sent() -> void:
	feed.push(_priority_state())
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent.size(), 1)
	feed.can_act = true # MatchService la riattiva a ogni stato
	feed.push(_priority_state()) # stesso tipo e promptVersion
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent.size(), 1, "nessun secondo invio per la stessa richiesta")
	assert_eq(table.view_for(98).highlight, "", "niente evidenziazioni dopo l'invio")


func test_send_failure_shows_note() -> void:
	feed.push(_priority_state())
	feed.can_act = false # riconnessione in corso
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent, [])
	assert_eq(_bar().note_text(), "Connecting, try again")
	assert_false(_bar().button("NEXT").disabled, "si può riprovare a mano")


func test_rejection_clears_all_auto_modes() -> void:
	feed.push(_priority_state())
	ctl.handle_key(_key(KEY_F4))
	assert_true(ctl.yield_turn)
	assert_eq(feed.sent.size(), 1)
	ctl.handle_key(_key(KEY_F6))
	feed.reject("no")
	assert_false(ctl.yield_turn)
	assert_false(ctl.yield_always)
	assert_eq(ctl.auto_pass_until, "")


## Senza richiesta i modi del riquadro Auto-pass (E, B, R…) si armano per le prossime priorità,
## come i loro bottoni; le cessioni (F3, F4, F6) restano legate a una richiesta. Nessun invio.
func test_auto_keys_without_prompt() -> void:
	assert_true(ctl.handle_key(_key(KEY_E)))
	assert_eq(ctl.auto_pass_until, "end_turn")
	assert_eq(feed.sent, [])
	assert_false(ctl.handle_key(_key(KEY_F3)))
	assert_false(ctl.yield_stack)
	assert_true(ctl.handle_key(_key(KEY_E)))
	assert_eq(ctl.auto_pass_until, "", "lo stesso tasto lo spegne")


func test_space_without_attackers_is_no_attack() -> void:
	settings.over["gameplay.confirm_empty_attack"] = true
	feed.push(_attackers_state())
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent, [], "chiede conferma")
	ctl.handle_key(_key(KEY_SPACE))
	assert_eq(feed.sent, [GameActions.declare_attackers([])])


func test_auto_pass_only_with_own_priority() -> void:
	feed.push(_priority_state())
	ctl.handle_key(_key(KEY_E))
	assert_eq(feed.sent.size(), 1)
	var s := _priority_state()
	s["step"] = "COMBAT_BEGIN"
	s["priorityPlayerId"] = "0"
	s["pendingAction"]["promptVersion"] = 89
	feed.push(s)
	assert_eq(feed.sent.size(), 1, "la priorità non è nostra: nessun passaggio automatico")


func test_option_without_id_goes_to_overlay() -> void:
	var p := _priority_prompt()
	p["cardOptions"].append({"name": "Senza id", "zone": "Hand"})
	feed.push(_state([], [_card(98, "Quirion Ranger")], [], p))
	assert_eq(ctl.family(feed.prompt), "overlay")
	_click(98)
	assert_eq(feed.sent, [])


func test_bar_widgets_gone_after_board_prompt() -> void:
	feed.push(_state([], [], [], {"type": "CHOOSE_TYPE", "message": "Type",
		"stringOptions": ["Elf"], "promptVersion": 3}))
	var old := _bar().button("Elf")
	assert_not_null(old)
	feed.can_act = true
	feed.push(_priority_state())
	assert_null(_bar().button("Elf"))
	feed.sent.clear()
	old.pressed.emit()
	assert_eq(feed.sent, [], "un widget vecchio non invia nulla")


func test_bar_refusal_falls_back_with_ok_decline() -> void:
	var raw := {"type": "CHOOSE_NUMBER", "message": "How many?", "min": 0, "promptVersion": 4}
	assert_eq(ctl.family(PendingAction.from_dict(raw)), "overlay")
	feed.push(_state([], [], [], raw))
	assert_eq(ctl.overlays.kind(), "generic", "finestra generica sopra il tavolo")
	assert_eq(ctl.overlays.src_text(), "How many?")
	assert_false(_bar().visible, "la barra non mostra la richiesta")
	var ok := ctl.overlays.button("OK")
	assert_not_null(ok)
	ok.pressed.emit()
	ok.pressed.emit()
	assert_eq(feed.sent, [{"type": "DECLINE"}], "un invio solo")


func test_space_presses_overlay_primary_but_not_sideboard() -> void:
	feed.push(_state([], [], [], {"type": "ARRANGE_CARDS", "message": "Scry", "contextType": "scry",
		"cardOptions": [{"id": 5, "name": "Forest", "zone": "Library"}], "promptVersion": 70}))
	assert_eq(ctl.overlays.kind(), "arrange")
	assert_true(ctl.handle_key(_key(KEY_SPACE)))
	assert_eq(feed.sent, [{"type": "ARRANGE_CARDS", "orderedCards": [5]}])
	feed.can_act = true
	feed.push(_state([], [], [], {"type": "CHOOSE_CARDS", "message": "Sideboard", "contextType": "sideboard",
		"min": 1, "max": 2, "cardOptions": [{"id": 0, "name": "Forest"}, {"id": 1, "name": "Lignify"}],
		"sideboardState": {"self": "EDITING", "opponent": "EDITING", "mainCount": 1}, "promptVersion": 71}))
	assert_eq(ctl.overlays.kind(), "sideboard")
	assert_false(ctl.handle_key(_key(KEY_SPACE)), "Spazio non conferma il sideboard")
	assert_eq(feed.sent.size(), 1)


## Fix round 2 del Task 18: un passaggio automatico respinto con retryOnMain non è una scelta
## dell'utente: gli automatismi restano e non compare il messaggio. Un clic respinto sì.
func test_auto_pass_rejected_retry_on_main_keeps_auto_modes() -> void:
	feed.push(_priority_state())
	ctl.handle_key(_key(KEY_E))
	assert_eq(feed.sent.size(), 1)
	feed.reject(MatchService.MSG_RETRY_ON_MAIN)
	assert_eq(ctl.auto_pass_until, "end_turn", "auto-pass mantenuto")
	assert_eq(_bar().note_text(), "")
	assert_eq(feed.sent.size(), 1, "nessun reinvio")
	# Clic dell'utente respinto: messaggio e automatismi spenti.
	_bar().button("NEXT").pressed.emit()
	assert_eq(feed.sent.size(), 2)
	feed.reject(MatchService.MSG_RETRY_ON_MAIN)
	assert_eq(_bar().note_text(), MatchService.MSG_RETRY_ON_MAIN)
	assert_eq(ctl.auto_pass_until, "")
