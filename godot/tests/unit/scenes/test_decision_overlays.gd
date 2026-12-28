extends GutTest
## DecisionOverlays: finestre sopra il tavolo (mulligan, scelte da zone nascoste, scry, ordini,
## danno, sideboard, finestra generica). MULLIGAN, ARRANGE_CARDS (scry 2), ASSIGN_DAMAGE e il
## sideboard ricalcano le richieste del replay `replay_pauper_1.esreplay`; le altre sono sintetiche
## con i nomi dei campi del codice del sito (vedi mappa API, "Finestre di decisione").


class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var requested: Array = []
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph
	func info(_n: String) -> Dictionary:
		return {}
	func request(names: Array) -> void:
		requested.append_array(names)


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


var cat: FakeCatalog
var ov: DecisionOverlays
var sent: Array = []


func before_each() -> void:
	sent = []
	cat = FakeCatalog.new()
	add_child_autofree(cat)
	ov = DecisionOverlays.new()
	ov.catalog = cat
	ov.local_seat = 1
	ov.send = func(a: Dictionary) -> bool:
		sent.append(a)
		return true
	add_child_autofree(ov)


# --- dati ---------------------------------------------------------------------------------------

func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "zone": "Hand"}
	d.merge(extra, true)
	return d


func _state(pending: Variant, hand1: Array = [], extra := {}) -> GameState:
	var d := {
		"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 1, "sequenceNumber": 1,
		"activePlayerId": "1", "priorityPlayerId": "1",
		"players": [
			{"id": "0", "name": "Player A", "life": 20, "librarySize": 33, "handSize": 7,
				"hand": [], "battlefield": [], "graveyard": [], "exile": []},
			{"id": "1", "name": "Player B", "life": 20, "librarySize": 33, "handSize": hand1.size(),
				"hand": hand1, "battlefield": [], "graveyard": [], "exile": []},
		],
		"stack": [], "pendingAction": pending,
	}
	d.merge(extra, true)
	return GameState.from_dict(d)


func _show(pending: Dictionary, hand1: Array = [], extra := {}) -> void:
	var st := _state(pending, hand1, extra)
	ov.show_prompt(st.pending_action, st)


## Bottoni visibili e attivi con cui rispondere (non "Hide" né la pillola).
func _answer_buttons(n: Node) -> Array:
	var out: Array = []
	for c in n.get_children():
		if c is Button and c.is_visible_in_tree() and not c.disabled and not c.is_queued_for_deletion() \
				and c.name != "Reduce" and c.name != "Pill":
			out.append(c)
		out.append_array(_answer_buttons(c))
	return out


func _press(label: String) -> void:
	var b := ov.button(label)
	assert_not_null(b, "bottone '%s'" % label)
	if b != null:
		b.pressed.emit()


## MULLIGAN del replay (promptVersion 3).
func _mulligan(options: Variant = ["Keep 7", "Mulligan"]) -> Dictionary:
	var p := {"type": "MULLIGAN", "message": "Keep this 7-card hand, or mulligan?", "promptVersion": 3}
	if options != null:
		p["stringOptions"] = options
	return p


func _hand7() -> Array:
	var names := ["Forest", "Llanowar Elves", "Quirion Ranger", "Forest", "Timberwatch Elf",
		"Lead the Stampede", "Avenging Hunter"]
	var out: Array = []
	for i in names.size():
		out.append(_card(100 + i, names[i]))
	return out


## Land Grant (Task 12): carte dal grimorio, scelta di una sola.
func _library_prompt(type := "CHOOSE_TARGETS", mn := 0, mx := 1) -> Dictionary:
	return {"type": type, "message": "Select a card from your library",
		"cardOptions": [
			{"id": 123, "name": "Forest", "zone": "Library", "types": ["Land"]},
			{"id": 124, "name": "Forest", "zone": "Library", "types": ["Land"]},
			{"id": 130, "name": "Elvish Mystic", "zone": "Library", "types": ["Creature"]},
			{"id": 131, "name": "Priest of Titania", "zone": "Library", "types": ["Creature"]},
		],
		"min": mn, "max": mx, "sourceCardName": "Land Grant", "promptVersion": 90}


## Scry 2 del replay (promptVersion 423).
func _scry() -> Dictionary:
	return {"type": "ARRANGE_CARDS", "message": "Arrange cards for Scry",
		"cardOptions": [
			{"id": 134, "name": "Winding Way", "zone": "Library", "types": ["Sorcery"]},
			{"id": 76, "name": "Generous Ent", "zone": "Library", "types": ["Creature"]}],
		"min": 0, "max": 2, "sourceCardName": "Undercity", "contextType": "scry", "promptVersion": 423}


## ASSIGN_DAMAGE del replay (promptVersion 409) con in più Chittering Rats, come il mockup.
func _damage(with_player := true, with_total := true) -> Dictionary:
	var opts: Array = [
		{"id": 4, "name": "Troll of Khazad-dûm", "zone": "Battlefield", "types": ["Creature"],
			"power": "7", "toughness": "6", "lethalDamage": 6},
		{"id": 9, "name": "Chittering Rats", "zone": "Battlefield", "types": ["Creature"],
			"power": "2", "toughness": "2", "lethalDamage": 2},
	]
	if with_player:
		opts.append({"id": -1, "name": "Player A (defender)", "zone": "Defender", "types": ["Player"]})
	var p := {"type": "ASSIGN_DAMAGE",
		"message": "Avenging Hunter deals 11 damage — divide it among the blockers; assign lethal to each before it tramples over.",
		"cardOptions": opts, "min": opts.size(), "max": opts.size(), "sourceCardName": "Avenging Hunter",
		"contextType": "combat_damage", "promptVersion": 409}
	if with_total:
		p["maxValue"] = 11
	return p


## Sideboard sintetico coi campi del replay (promptVersion 441): 5 carte, mazzo da 3 a 5.
func _sideboard(self_status := "EDITING", extra_state := {}) -> Dictionary:
	var names := ["Generous Ent", "Generous Ent", "Forest", "Lignify", "Faerie Macabre"]
	var opts: Array = []
	for i in names.size():
		opts.append({"id": i, "name": names[i], "zone": "Sideboard", "types": ["Creature"]})
	var sb := {"self": self_status, "opponent": "EDITING", "sealed": false,
		"deadlineMs": 1000000 + 90000, "mainCount": 3, "mode": "SIDEBOARD"}
	sb.merge(extra_state, true)
	return {"type": "CHOOSE_CARDS", "message": "Sideboard for Player B", "cardOptions": opts,
		"min": 3, "max": 5, "contextType": "sideboard", "sideboardState": sb, "promptVersion": 441}


func _sb_extra() -> Dictionary:
	return {"clock": {"serverNowMs": 1000000}, "sideboarding": true,
		"matchScore": {"gamesPlayed": 1, "gameNumber": 2}}


# --- test ---------------------------------------------------------------------------------------

func test_mulligan_keep() -> void:
	_show(_mulligan(), _hand7())
	assert_eq(ov.kind(), "mulligan")
	assert_true(ov.is_open())
	assert_eq(ov.body().card_count(), 7, "la mano grande")
	assert_eq(ov.src_text(), "Keep this 7-card hand, or mulligan?", "il messaggio del server resta com'è")
	assert_not_null(ov.button("Mulligan"))
	_press("Keep 7")
	assert_eq(sent, [{"type": "KEEP_HAND", "keepHand": true}])
	_show(_mulligan(["Keep 6", "Mulligan", "Serum Powder"]), _hand7())
	sent.clear()
	_press("Mulligan")
	_press("Serum Powder")
	assert_eq(sent, [{"type": "MULLIGAN", "keepHand": false},
		{"type": "MULLIGAN_SPECIAL", "stringValue": "Serum Powder"}])


## Le CardView visibili dentro `n` (ricorsivo).
func _card_views(n: Node) -> Array:
	var out: Array = []
	for c in n.get_children():
		if c is CardView and not c.is_queued_for_deletion():
			out.append(c)
		out.append_array(_card_views(c))
	return out


## Nella griglia del mulligan (e nelle altre finestre) niente "0/0" su terre e stregonerie: il
## server manda power/toughness 0 anche per loro.
func test_overlay_cards_show_pt_only_for_creatures() -> void:
	var hand := [
		_card(100, "Forest", {"types": ["Land"], "power": 0, "toughness": 0}),
		_card(101, "Lead the Stampede", {"types": ["Sorcery"], "power": 0, "toughness": 0}),
		_card(102, "Llanowar Elves", {"types": ["Creature"], "power": 1, "toughness": 1}),
	]
	_show(_mulligan(), hand)
	var views := _card_views(ov.body())
	assert_eq(views.size(), 3)
	var with_pt: Array = []
	for v: CardView in views:
		if v._pt_panel.visible:
			with_pt.append(v.card.name)
	assert_eq(with_pt, ["Llanowar Elves"])
	var lib := _library_prompt()
	for o in lib["cardOptions"]:
		o["power"] = 0 if o["types"] == ["Land"] else 1
		o["toughness"] = 0 if o["types"] == ["Land"] else 1
	_show(lib)
	with_pt = []
	for v: CardView in _card_views(ov.body()):
		if v._pt_panel.visible:
			with_pt.append(v.card.name)
	assert_eq(with_pt, ["Elvish Mystic", "Priest of Titania"])


func test_choose_from_library_min_max() -> void:
	_show(_library_prompt())
	assert_eq(ov.kind(), "choose")
	assert_eq(ov.title_text(), "Choose from your library")
	var body := ov.body()
	assert_eq(body.visible_ids(), [123, 124, 130, 131])
	assert_true(ov.button("CONFIRM").disabled, "niente scelto")
	body.toggle(123)
	assert_false(ov.button("CONFIRM").disabled)
	body.toggle(124) # max 1: sostituisce
	assert_eq(body.selection(), [124])
	body.set_filter("Land")
	assert_eq(body.visible_ids(), [123, 124])
	body.set_filter("")
	body.set_search("myst")
	assert_eq(body.visible_ids(), [130])
	body.set_search("")
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_TARGETS", "targets": [124]}])
	sent.clear()
	_press("Choose none")
	assert_eq(sent, [{"type": "DECLINE"}], "min 0: rinuncia con DECLINE, come la finestra del sito")
	# CHOOSE_CARDS da 2 a 2: niente rinuncia, conferma solo con due carte, nell'ordine di scelta.
	_show(_library_prompt("CHOOSE_CARDS", 2, 2))
	sent.clear()
	assert_null(ov.button("Choose none"))
	ov.body().toggle(131)
	assert_true(ov.button("CONFIRM").disabled)
	ov.body().toggle(123)
	ov.body().toggle(130) # già due: ignorata
	assert_eq(ov.body().selection(), [131, 123])
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_CARDS", "orderedCards": [131, 123]}])


func test_arrange_top_bottom_payload() -> void:
	_show(_scry())
	assert_eq(ov.kind(), "arrange")
	assert_eq(ov.title_text(), "Scry 2")
	var body := ov.body()
	assert_eq(body.top(), [134, 76])
	assert_eq(body.bottom(), [])
	body.toggle(76)
	assert_eq(body.top(), [134])
	assert_eq(body.bottom(), [76])
	_press("CONFIRM")
	assert_eq(sent, [{"type": "ARRANGE_CARDS", "orderedCards": [134]}], "solo le carte in cima")
	body.move(76, "top", 0)
	assert_eq(body.top(), [76, 134])
	sent.clear()
	_press("CONFIRM")
	assert_eq(sent, [{"type": "ARRANGE_CARDS", "orderedCards": [76, 134]}], "come nel replay")
	# Tutte in fondo: lista vuota.
	body.toggle(76)
	body.toggle(134)
	sent.clear()
	_press("CONFIRM")
	assert_eq(sent, [{"type": "ARRANGE_CARDS", "orderedCards": []}])
	# Surveil: la seconda corsia è il cimitero.
	var sv := _scry()
	sv["contextType"] = "surveil"
	_show(sv)
	assert_eq(ov.body().lane_labels(), ["Top", "Graveyard"])
	# ORDER_BLOCKERS: una sola corsia, si mandano tutti gli id nell'ordine.
	_show({"type": "ORDER_BLOCKERS", "message": "Order blockers", "promptVersion": 12, "cardOptions": [
		{"id": 10, "name": "Generous Ent"}, {"id": 11, "name": "Avenging Hunter"}, {"id": 12, "name": "Llanowar Elves"}]})
	assert_eq(ov.kind(), "arrange")
	assert_eq(ov.body().lane_labels(), ["Order"])
	ov.body().toggle(10) # in una sola corsia il clic non sposta
	ov.body().move(12, "top", 0)
	sent.clear()
	_press("CONFIRM")
	assert_eq(sent, [{"type": "ORDER_BLOCKERS", "orderedCards": [12, 10, 11]}])


func test_assign_damage_lethal_and_total() -> void:
	_show(_damage())
	assert_eq(ov.kind(), "damage")
	assert_eq(ov.title_text(), "Assign damage")
	var body := ov.body()
	assert_eq(body.total(), 11, "totale da maxValue")
	assert_eq(body.lethal(), [6, 2, -1])
	assert_eq(body.amounts(), [6, 2, 3], "si parte dal letale, il resto al giocatore")
	assert_eq(body.remaining(), 0)
	assert_false(ov.button("CONFIRM").disabled)
	body.step(2, 1)
	assert_eq(body.amounts(), [6, 2, 3], "oltre il totale no")
	body.step(0, -1)
	assert_eq(body.amounts(), [5, 2, 0], "sotto il letale il giocatore torna a 0, come nel sito")
	assert_eq(body.remaining(), 4)
	assert_true(ov.button("CONFIRM").disabled)
	body.step(2, 1)
	assert_eq(body.amounts(), [5, 2, 0], "giocatore bloccato finché i bloccanti non hanno il letale")
	body.step(1, 9)
	assert_eq(body.amounts(), [5, 6, 0], "al massimo il danno rimasto")
	body.step(0, 1)
	assert_eq(body.amounts(), [5, 6, 0], "niente da assegnare")
	body.step(1, -4)
	body.step(0, 1)
	assert_eq(body.amounts(), [6, 2, 0])
	body.step(2, 3)
	assert_eq(body.amounts(), [6, 2, 3])
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_CARDS", "orderedCards": [6, 2, 3]}])


func test_auto_assign() -> void:
	_show(_damage())
	var body := ov.body()
	body.step(0, -6)
	body.step(1, -2)
	assert_eq(body.amounts(), [0, 0, 0])
	_press("Auto-assign")
	assert_eq(body.amounts(), [6, 2, 3])
	assert_eq(sent, [], "l'automatico non invia")
	# Senza giocatore (niente travolgere): il resto all'ultimo bloccante.
	_show(_damage(false))
	ov.body().auto_assign()
	assert_eq(ov.body().amounts(), [6, 5])
	# Senza maxValue il totale si legge dal messaggio.
	_show(_damage(true, false))
	assert_eq(ov.kind(), "damage")
	assert_eq(ov.body().total(), 11)
	# Letale assente: resistenza meno danno già subito.
	var p := _damage(false)
	p["cardOptions"][0].erase("lethalDamage")
	p["cardOptions"][0]["damage"] = 2
	_show(p)
	assert_eq(ov.body().lethal(), [4, 2])
	assert_eq(ov.body().amounts(), [4, 7])
	# DIVIDE_SHIELD: stessa finestra, altro titolo, stessa azione.
	var sh := _damage(false)
	sh["type"] = "DIVIDE_SHIELD"
	_show(sh)
	assert_eq(ov.title_text(), "Divide the shield")
	sent.clear()
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_CARDS", "orderedCards": [6, 5]}])


func test_sideboard_swap_and_submit() -> void:
	_show(_sideboard(), [], _sb_extra())
	assert_eq(ov.kind(), "sideboard")
	assert_eq(ov.title_text(), "Sideboard · game 2")
	var body := ov.body()
	assert_eq(body.main_indices(), [0, 1, 2], "i primi mainCount")
	assert_eq(body.side_indices(), [3, 4])
	body.swap(1)
	assert_eq(body.main_indices(), [0, 2])
	_press("SUBMIT DECK")
	assert_eq(sent, [], "mazzo sotto il minimo: niente invio")
	assert_ne(ov.note_text(), "")
	body.swap(4)
	assert_eq(body.main_indices(), [0, 2, 4])
	_press("SUBMIT DECK")
	assert_eq(sent, [{"type": "SIDEBOARD_SUBMIT", "orderedCards": [0, 2, 4]}])
	# Timer: deadlineMs meno l'ora del server (90 s), corretto per lo scarto con l'orologio locale.
	assert_almost_eq(body.remaining_secs(), 90.0, 2.0)
	assert_string_contains(ov.button("SUBMIT DECK").get_parent().get_parent().get_node("Info").text,
		"Opponent editing")
	# Stesso promptVersion, avversario pronto: si aggiorna senza perdere le modifiche.
	var again := _state(_sideboard("EDITING", {"opponent": "SUBMITTED"}), [], _sb_extra())
	ov.update_prompt(again.pending_action, again)
	assert_eq(ov.body(), body)
	assert_eq(body.main_indices(), [0, 2, 4])
	assert_string_contains(ov.button("SUBMIT DECK").get_parent().get_parent().get_node("Info").text,
		"Opponent ready")
	# Senza modifiche "Keep as is" rinuncia subito (finestra nuova: si chiude prima).
	ov.clear()
	_show(_sideboard(), [], _sb_extra())
	sent.clear()
	_press("Keep as is")
	assert_eq(sent, [{"type": "DECLINE"}])
	# Con modifiche chiede prima conferma.
	ov.clear()
	_show(_sideboard(), [], _sb_extra())
	sent.clear()
	ov.body().swap(0)
	_press("Keep as is")
	assert_eq(sent, [])
	_press("Discard changes")
	assert_eq(sent, [{"type": "DECLINE"}])
	# Già inviato: mazzo in sola lettura dagli id inviati, si può ritirare.
	ov.clear()
	_show(_sideboard("SUBMITTED", {"submittedMainIds": [0, 2, 4]}), [], _sb_extra())
	sent.clear()
	ov.body().swap(0)
	assert_eq(ov.body().main_indices(), [0, 2, 4])
	assert_null(ov.button("SUBMIT DECK"))
	_press("Withdraw")
	assert_eq(sent, [{"type": "SIDEBOARD_WITHDRAW"}])


func test_generic_unknown_type() -> void:
	_show({"type": "VOTE", "message": "Vote for grace or condemnation",
		"stringOptions": ["Grace", "Condemnation"], "promptVersion": 5})
	assert_eq(ov.kind(), "generic")
	assert_eq(ov.src_text(), "Vote for grace or condemnation")
	assert_null(ov.button("OK"), "con i valori del server niente OK che rinuncia")
	_press("Condemnation")
	assert_eq(sent, [{"type": "VOTE", "stringValue": "Condemnation"}])
	# Con carte: si scelgono e si conferma con orderedCards.
	_show({"type": "PICK_SOMETHING", "message": "Pick", "min": 1, "max": 1, "promptVersion": 6,
		"cardOptions": [{"id": 5, "name": "Forest"}, {"id": 6, "name": "Island"}]})
	sent.clear()
	ov.body().toggle_card(6)
	_press("CONFIRM")
	assert_eq(sent, [{"type": "PICK_SOMETHING", "orderedCards": [6]}])
	# Con modalità.
	_show({"type": "CHOOSE_WHATEVER", "message": "Mode", "promptVersion": 7,
		"modeOptions": [{"index": 2, "description": "Draw"}, {"index": 4, "description": "Gain"}]})
	sent.clear()
	ov.body().toggle_mode(4)
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_WHATEVER", "orderedCards": [4]}])
	# Tipo sconosciuto senza opzioni: come il sito, Accetta (YES) e Rifiuta (NO); niente OK.
	_show({"type": "MYSTERY", "message": "?", "promptVersion": 8})
	sent.clear()
	assert_null(ov.button("OK"))
	_press("Accept")
	assert_eq(sent, [{"type": "YES"}])
	_show({"type": "MYSTERY", "message": "?", "promptVersion": 10})
	sent.clear()
	_press("Decline")
	assert_eq(sent, [{"type": "NO"}])
	# Per PRIORITY passa.
	_show({"type": "PRIORITY", "message": "Your priority", "promptVersion": 9})
	sent.clear()
	_press("OK")
	assert_eq(sent, [{"type": "PASS_PRIORITY"}])


func test_generic_missing_fields_no_crash() -> void:
	var bad: Array = [
		{},
		{"type": "ASSIGN_DAMAGE", "message": "Assign"},
		{"type": "ASSIGN_DAMAGE", "message": "no number here", "cardOptions": [{"id": 1, "name": "X"}]},
		{"type": "CHOOSE_CARDS", "message": "x", "cardOptions": "garbage"},
		{"type": "CHOOSE_TARGETS", "cardOptions": [1, "x", null, {}]},
		{"type": "ARRANGE_CARDS", "cardOptions": [1, {"name": "no id"}]},
		{"type": "ORDER_ATTACKERS", "cardOptions": null},
		{"type": "CHOOSE_CARDS", "contextType": "sideboard", "sideboardState": "x", "cardOptions": [{"id": 0}]},
		{"type": "MULLIGAN", "stringOptions": "x"},
		{"type": 42, "message": null, "stringOptions": [null, 3], "modeOptions": [null, {"index": "a"}]},
		{"type": "CHOOSE_CARDS", "min": 2, "max": 2, "cardOptions": [{"id": 1, "name": "A"}]},
		{"type": "CHOOSE_TARGETS", "min": 2, "max": 2, "cardOptions": [{"id": 1, "name": "A", "zone": "Library"}, {"name": "no id"}]},
		{"type": "MYSTERY", "min": 3, "cardOptions": [{"id": 1, "name": "A"}]},
		{"type": "CHOOSE_WHATEVER", "min": 2, "modeOptions": [{"index": 0, "description": "x"}]},
		{"type": "DECLARE_ATTACKERS", "cardOptions": [{"name": "no id"}]},
		{"type": "DECLARE_BLOCKERS", "cardOptions": [{"name": "no id"}]},
		{"type": "PAY_MANA", "cardOptions": [{"name": "no id"}]},
	]
	for d in bad:
		ov.show_prompt(PendingAction.from_dict(d), null)
		assert_true(ov.is_open(), "finestra aperta per %s" % str(d))
		var answers := _answer_buttons(ov)
		assert_gt(answers.size(), 0, "almeno un bottone per rispondere a %s" % str(d))
	ov.show_prompt(null, null)
	assert_false(ov.is_open())
	# Danno senza totale né opzioni: finestra generica; OK rinuncia.
	ov.show_prompt(PendingAction.from_dict({"type": "ASSIGN_DAMAGE", "message": "Assign"}), null)
	assert_eq(ov.kind(), "generic")
	sent.clear()
	_press("OK")
	assert_eq(sent, [{"type": "DECLINE"}])


func test_minimize_restore() -> void:
	_show(_mulligan(), _hand7())
	assert_true(ov.panel_visible())
	assert_false(ov.pill().visible)
	_press("Hide")
	assert_true(ov.is_minimized())
	assert_false(ov.panel_visible(), "il tavolo resta visibile")
	assert_true(ov.pill().visible)
	assert_eq(ov.pill().text, "Show prompt")
	ov.pill().pressed.emit()
	assert_false(ov.is_minimized())
	assert_true(ov.panel_visible())
	assert_false(ov.pill().visible)
	assert_eq(sent, [], "ridurre non invia nulla")
	# Una nuova richiesta riapre la finestra.
	ov.minimize()
	_show(_scry())
	assert_false(ov.is_minimized())
	ov.clear()
	assert_false(ov.is_open())
	assert_false(ov.pill().visible)


func test_stale_widget_sends_nothing() -> void:
	_show(_mulligan(), _hand7())
	var old := ov.button("Keep 7")
	_show(_scry())
	old.pressed.emit()
	assert_eq(sent, [], "un bottone di una richiesta vecchia non invia")


func test_controller_routes_overlays_single_send() -> void:
	var table: Table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	add_child_autofree(table)
	var feed := FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	table.set_feed(feed)
	var ctl := DecisionController.new()
	add_child_autofree(ctl)
	ctl.bind(feed, table)
	assert_not_null(ctl.overlays, "il controller crea le finestre")
	var o: DecisionOverlays = ctl.overlays
	var d := {
		"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"activePlayerId": "1", "priorityPlayerId": "1",
		"players": [
			{"id": "0", "name": "Player A", "life": 20, "hand": [], "battlefield": [], "graveyard": [], "exile": []},
			{"id": "1", "name": "Player B", "life": 20, "hand": [], "battlefield": [], "graveyard": [], "exile": []}],
		"stack": [], "pendingAction": _scry(),
	}
	feed.push(d)
	assert_eq(o.kind(), "arrange")
	o.button("CONFIRM").pressed.emit()
	o.button("CONFIRM").pressed.emit()
	assert_eq(feed.sent.size(), 1, "un invio solo")
	assert_true(o.button("CONFIRM").disabled)
	feed.reject("Not allowed")
	assert_false(o.button("CONFIRM").disabled, "rifiuto: la finestra si riattiva")
	assert_eq(o.note_text(), "Not allowed")
	# Rifiuto con la finestra ridotta: si riapre.
	o.button("CONFIRM").pressed.emit()
	o.minimize()
	feed.reject("Again")
	assert_false(o.is_minimized(), "il rifiuto riapre la finestra")
	assert_eq(o.note_text(), "Again")
	# Richiesta del tavolo: la finestra si chiude.
	d["pendingAction"] = {"type": "PRIORITY", "message": "p", "cardOptions": [], "promptVersion": 424}
	feed.can_act = true
	feed.push(d)
	assert_false(o.is_open())
	# Fine partita e connessione chiusa chiudono la finestra.
	d["pendingAction"] = _scry()
	d["pendingAction"]["promptVersion"] = 500
	feed.can_act = true
	feed.push(d)
	assert_true(o.is_open())
	feed.game_over.emit({})
	assert_false(o.is_open(), "game_over chiude")
	d["pendingAction"]["promptVersion"] = 501
	feed.push(d)
	assert_true(o.is_open())
	feed.connection_changed.emit("ended")
	assert_false(o.is_open(), "connessione finita chiude")


func test_choose_unreachable_min_goes_generic_with_exit() -> void:
	# Una sola opzione valida per un minimo di 2: la griglia non potrebbe mai confermare.
	_show({"type": "CHOOSE_CARDS", "message": "Choose two", "min": 2, "max": 2, "promptVersion": 20,
		"cardOptions": [{"id": 1, "name": "Forest", "zone": "Library"}]})
	assert_eq(ov.kind(), "generic")
	assert_true(ov.button("CONFIRM").disabled)
	_press("Decline")
	assert_eq(sent, [{"type": "DECLINE"}])
	# Opzioni senza id scartate: generica; qui la conferma è raggiungibile con l'opzione valida.
	_show({"type": "CHOOSE_TARGETS", "message": "Choose", "min": 1, "max": 1, "promptVersion": 21,
		"cardOptions": [{"id": 1, "name": "Forest", "zone": "Library"}, {"name": "senza id", "zone": "Library"}]})
	assert_eq(ov.kind(), "generic")
	sent.clear()
	ov.body().toggle_card(1)
	_press("CONFIRM")
	assert_eq(sent, [{"type": "CHOOSE_TARGETS", "targets": [1]}])


func test_generic_board_types_use_their_format() -> void:
	_show({"type": "DECLARE_ATTACKERS", "message": "Declare attackers", "promptVersion": 30,
		"cardOptions": [{"name": "senza id"}]})
	assert_eq(ov.kind(), "generic")
	assert_null(ov.button("CONFIRM"), "mai orderedCards per i tipi del tavolo")
	_press("No attack")
	assert_eq(sent, [{"type": "DECLARE_ATTACKERS", "attackers": []}])
	_show({"type": "DECLARE_BLOCKERS", "message": "Declare blockers", "promptVersion": 31,
		"cardOptions": [{"name": "senza id"}]})
	sent.clear()
	assert_null(ov.button("CONFIRM"))
	_press("No blocks")
	assert_eq(sent, [{"type": "DECLARE_BLOCKERS", "blockers": {}}])
	_show({"type": "PAY_MANA", "message": "Pay {1}", "promptVersion": 32, "cardOptions": [{"name": "senza id"}]})
	sent.clear()
	assert_null(ov.button("CONFIRM"))
	_press("Auto Pay")
	_press("Don't Pay")
	assert_eq(sent, [{"type": "AUTO_PAY"}, {"type": "DECLINE"}])


func test_generic_unknown_strings_have_no() -> void:
	_show({"type": "VOTE", "message": "Vote", "stringOptions": ["Grace"], "promptVersion": 40})
	_press("No")
	assert_eq(sent, [{"type": "NO"}], "tipo sconosciuto: rinuncia con NO, come il sito")
	# Tipo noto al sito: la rinuncia è DECLINE.
	_show({"type": "CHOOSE_TYPE", "message": "Type", "stringOptions": ["Elf"], "promptVersion": 41})
	assert_eq(ov.kind(), "generic")
	sent.clear()
	_press("Decline")
	assert_eq(sent, [{"type": "DECLINE"}])


func test_sideboard_keeps_edits_on_new_prompt_version() -> void:
	_show(_sideboard(), [], _sb_extra())
	var body := ov.body()
	body.swap(0)
	var p2 := _sideboard()
	p2["promptVersion"] = 442
	_show(p2, [], _sb_extra())
	assert_eq(ov.body(), body, "stessa finestra")
	assert_eq(body.main_indices(), [1, 2], "modifiche conservate")
	_press("Keep as is")
	_press("Discard changes")
	assert_eq(sent, [{"type": "DECLINE"}])
	# Inviato: il mazzo diventa quello inviato e compare Ritira.
	var p3 := _sideboard("SUBMITTED", {"submittedMainIds": [0, 1, 4]})
	p3["promptVersion"] = 443
	_show(p3, [], _sb_extra())
	assert_eq(ov.body(), body)
	assert_eq(body.main_indices(), [0, 1, 4])
	assert_not_null(ov.button("Withdraw"))
	# Altra gara: finestra nuova.
	var extra := _sb_extra()
	extra["matchScore"] = {"gamesPlayed": 2}
	_show(_sideboard(), [], extra)
	assert_ne(ov.body(), body)
	assert_eq(ov.title_text(), "Sideboard · game 3")


func test_footer_buttons_right_aligned_without_info() -> void:
	_show(_mulligan(), _hand7())
	var row: HBoxContainer = ov.button("Mulligan").get_parent()
	assert_true(row.size_flags_horizontal & Control.SIZE_EXPAND != 0, "senza testo i bottoni restano a destra")


func _window() -> Control:
	return ov.get_node("Veil").get_parent().get_child(1).get_child(0) as Control


func test_fit_width_follows_resize() -> void:
	_show(_mulligan(), _hand7())
	ov.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ov.size = Vector2(1000, 700)
	assert_almost_eq(_window().custom_minimum_size.x, 1000 * 0.7, 1.0, "finestra stretta: la frazione dello schermo")


## A risoluzioni grandi la finestra segue il contenuto (7 carte da 140 + spazi + margini), con un
## massimo, ed è centrata: niente pannello da 1870 px con le carte in mezzo.
func test_overlay_width_fits_content_when_large() -> void:
	_show(_mulligan(), _hand7())
	ov.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ov.size = Vector2(2560, 1440)
	await wait_process_frames(3)
	var want := 7 * 140.0 + 6 * 12.0 + 44.0
	assert_almost_eq(_window().custom_minimum_size.x, want, 1.0)
	assert_almost_eq(_window().size.x, want, 2.0)
	var r := _window().get_global_rect()
	assert_almost_eq(r.get_center().x, ov.get_global_rect().get_center().x, 2.0, "centrata")
	# Pochi bersagli: finestra piccola, non metà schermo.
	_show(_library_prompt())
	await wait_process_frames(3)
	assert_lt(_window().size.x, 1000.0)
	# Il sideboard resta largo ma con un tetto.
	_show(_sideboard(), [], _sb_extra())
	await wait_process_frames(3)
	assert_lte(_window().custom_minimum_size.x, DecisionOverlays.MAX_PANEL_WIDTH)
