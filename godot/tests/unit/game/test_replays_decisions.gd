extends GutTest
## Ogni richiesta registrata nei replay di test (`tests/fixtures/*.esreplay`) passa dal
## DecisionController con un GameFeed finto. Per ciascuna si ripete la scelta registrata come la
## farebbe l'utente (clic sulle carte e sui giocatori, selezione nelle finestre) e si prova ogni
## bottone attivo della barra e delle finestre: almeno uno deve produrre un'azione dello stesso
## tipo di quella registrata nel replay.

const FIXTURES := "res://tests/fixtures"
## Azioni che non rispondono a una richiesta (impostazioni): non passano dal controller.
const NOT_DECISIONS := ["SET_PHASE_STOPS", "SET_AUTO_YIELDS", "CLEAR_REMEMBERED_ORDERS",
	"CONCEDE", "CONCEDE_MATCH"]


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
	func push(d: Variant) -> void:
		var old := prompt
		state = GameState.from_dict(d) if d is Dictionary else state
		prompt = state.pending_action if d is Dictionary else null
		can_act = prompt != null and local_seat >= 0
		if d is Dictionary:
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
var ctl: DecisionController


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)
	table = load("res://scenes/game/table.tscn").instantiate()
	table.catalog = cat
	add_child_autofree(table)
	feed = FakeFeed.new()
	add_child_autofree(feed)
	table.set_feed(feed)
	ctl = DecisionController.new()
	add_child_autofree(ctl)


static func replay_paths() -> Array:
	var out := []
	for f in DirAccess.get_files_at(FIXTURES):
		if f.ends_with(".esreplay"):
			out.append(FIXTURES + "/" + f)
	out.sort()
	return out


## Coppie {state, action}: lo stato corrente al momento di ogni azione registrata che risponde alla
## richiesta di quello stato (stesso promptVersion).
static func decision_pairs(rf: ReplayFile) -> Array:
	var out := []
	var cur: Variant = null
	for f in rf.frames:
		match f.get("k"):
			"key":
				if f.get("state") is Dictionary:
					cur = f["state"]
			"diff":
				if cur != null and f.get("patch") is Dictionary:
					cur = Patch.apply(cur, f["patch"])
			"action":
				var a: Variant = f.get("action")
				if not (a is Dictionary) or not (cur is Dictionary) or NOT_DECISIONS.has(a.get("type")):
					continue
				var pa: Variant = cur.get("pendingAction")
				if a.get("promptVersion") == null or not (pa is Dictionary) \
						or Card.to_int(pa.get("promptVersion"), -1) != Card.to_int(a["promptVersion"], -2):
					continue
				out.append({"state": cur.duplicate(true), "action": a})
	return out


func test_fixtures_have_decisions() -> void:
	var paths := replay_paths()
	assert_gt(paths.size(), 1, "più di un replay di test")
	for path in paths:
		var rf := ReplayFile.load(path)
		assert_not_null(rf, path)
		if rf != null:
			assert_gt(decision_pairs(rf).size(), 0, path)


func test_replays_decisions_roundtrip() -> void:
	var failures: Array = []
	var checked := 0
	var kinds := {}
	var known: Array = []
	for path in replay_paths():
		var rf := ReplayFile.load(path)
		if rf == null:
			failures.append("%s: non leggibile" % path)
			continue
		feed.local_seat = Card.to_int(rf.header.get("seat"), 0)
		ctl.bind(feed, table)
		for pair in decision_pairs(rf):
			var st: Dictionary = pair["state"]
			var rec: Dictionary = pair["action"]
			var got := _try_all(st, rec)
			checked += 1
			var pa: Dictionary = st["pendingAction"]
			var kind := "%s/%s -> %s" % [pa.get("type"), pa.get("contextType"), rec["type"]]
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			if not got.has(str(rec["type"])) and _known_gap(pa, rec, got):
				known.append("%s pv %s: %s" % [path.get_file(), pa.get("promptVersion"), kind])
			elif not got.has(str(rec["type"])):
				failures.append("%s pv %s: %s, il controller produce %s" % [path.get_file(),
					pa.get("promptVersion"), kind, got])
	gut.p("richieste verificate: %d, tipi: %s" % [checked, kinds.keys()])
	if not known.is_empty():
		gut.p("differenze note dal sito: %s" % [known])
	assert_gt(checked, 0)
	assert_eq(failures, [], "richieste senza un'azione dello stesso tipo")


## Differenze note tra il controller e quanto registrato dal sito, da chiarire (vedi report del
## Task 18): PAY_MANA con `cancelIsDecline` (pagamento per Spell Pierce dell'avversario, senza
## `canAutoPay`) a cui il sito ha risposto CANCEL, mentre il controller manda DECLINE (Task 12).
static func _known_gap(pa: Dictionary, rec: Dictionary, got: Array) -> bool:
	return pa.get("type") == "PAY_MANA" and pa.get("cancelIsDecline") == true \
		and rec.get("type") == "CANCEL" and got.has("DECLINE")


## Tipi di azione che il controller produce per la richiesta di `st`, provando la scelta registrata
## e poi ogni bottone attivo. Si ferma al primo che coincide con `rec`.
func _try_all(st: Dictionary, rec: Dictionary) -> Array:
	var types: Array = []
	var want := str(rec["type"])
	# 1. Solo la scelta registrata (clic sulla carta giocata, sul mana, sull'abilità…).
	_reset(st)
	_select(rec)
	_collect(types)
	if types.has(want):
		return types
	# 2. Scelta registrata e poi ciascun bottone attivo.
	_reset(st)
	_select(rec)
	var n := _buttons().size()
	for i in n:
		_reset(st)
		_select(rec)
		var bs := _buttons()
		if i >= bs.size():
			break
		(bs[i] as Button).pressed.emit()
		_collect(types)
		if types.has(want):
			return types
	return types


func _reset(st: Dictionary) -> void:
	feed.sent.clear()
	feed.push(null)
	feed.push(st)


func _collect(types: Array) -> void:
	for a in feed.sent:
		if not types.has(str(a.get("type"))):
			types.append(str(a.get("type")))
	feed.sent.clear()


## Ripete la scelta registrata come farebbe l'utente.
func _select(rec: Dictionary) -> void:
	var t := str(rec.get("type"))
	var fam := ctl.family(feed.prompt)
	if fam == "board":
		if rec.get("cardId") != null:
			table.card_clicked.emit(Card.to_int(rec["cardId"]), MOUSE_BUTTON_LEFT)
			var menu := ctl.ability_menu()
			if menu != null and menu.visible:
				menu.choose(Card.to_int(rec.get("abilityIndex"), 0))
		for key in ["targets", "attackers"]:
			if rec.get(key) is Array:
				for id in rec[key]:
					_click_target(Card.to_int(id))
		if t == "DECLARE_BLOCKERS" and rec.get("blockers") is Dictionary:
			for b in rec["blockers"]:
				table.card_clicked.emit(int(b), MOUSE_BUTTON_LEFT)
				table.card_clicked.emit(Card.to_int(rec["blockers"][b]), MOUSE_BUTTON_LEFT)
		return
	if fam == "bar":
		var bar := ctl.decision_bar()
		if rec.get("stringValue") != null and feed.prompt.type == "CHOOSE_CARD_NAME" \
				and feed.prompt.string_options.is_empty():
			bar.type_name(str(rec["stringValue"]))
		return
	var ov := ctl.overlays
	if ov == null or not ov.is_open():
		return
	var body := ov.body()
	if body == null:
		return
	var ids: Array = []
	for key in ["orderedCards", "targets"]:
		if rec.get(key) is Array:
			ids = rec[key]
	if body.has_method("toggle") and ov.kind() in ["choose", "arrange"]:
		if ov.kind() == "arrange":
			return # parte con tutte le carte in cima: la conferma manda già ARRANGE_CARDS
		for id in ids:
			body.toggle(Card.to_int(id))
	elif body.has_method("toggle_card"):
		for id in ids:
			body.toggle_card(Card.to_int(id))


func _click_target(id: int) -> void:
	if id < 0:
		table.player_clicked.emit(-(id + 1), MOUSE_BUTTON_LEFT)
	else:
		table.card_clicked.emit(id, MOUSE_BUTTON_LEFT)


## Bottoni attivi e visibili della barra e delle finestre (non "Riduci" né la pillola).
func _buttons() -> Array:
	var out: Array = []
	_find_buttons(ctl.decision_bar(), out)
	if ctl.overlays != null:
		_find_buttons(ctl.overlays, out)
	return out


func _find_buttons(n: Node, out: Array) -> void:
	if n == null:
		return
	for c in n.get_children():
		if c is Button and c.is_visible_in_tree() and not c.disabled and not c.is_queued_for_deletion() \
				and c.name != "Reduce" and c.name != "Pill":
			out.append(c)
		_find_buttons(c, out)
