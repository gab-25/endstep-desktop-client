extends VBoxContainer
## CHOOSE_CARDS e CHOOSE_TARGETS con carte fuori dal tavolo (grimorio, cimitero, esilio…):
## griglia con filtri per tipo e ricerca, selezione da `min` a `max` nell'ordine dei clic.
## Invia CHOOSE_CARDS {orderedCards} oppure CHOOSE_TARGETS {targets}. "Choose none" invia
## DECLINE, come la finestra del sito, se `mandatory` è false o (senza `mandatory`) `min` è 0.

const CARD_SIZE := Vector2(120, 168)
## Tipo principale per i filtri, in ordine di precedenza, con l'etichetta del chip.
const TYPE_ORDER := ["Land", "Creature", "Planeswalker", "Instant", "Sorcery", "Artifact",
	"Enchantment", "Battle"]
## Etichette dei chip (si traducono con tr() quando si usano).
const TYPE_LABELS := {"Land": "Lands", "Creature": "Creatures", "Planeswalker": "Planeswalkers",
	"Instant": "Instants", "Sorcery": "Sorceries", "Artifact": "Artifacts",
	"Enchantment": "Enchantments", "Battle": "Battles", "": "Other"}
const OTHER := "~"
const ZONE_TITLES := {"library": "Choose from your library", "graveyard": "Choose from a graveyard",
	"exile": "Choose from exile", "hand": "Choose from your hand"}

var host: DecisionOverlays
var _p: PendingAction
var _opts: Array = [] # [{id, name, type, card}]
var _sel: Array = []
var _filter := ""
var _search := ""
var _views := {} # id -> CardView
var _chips: Array[Button] = []
var _grid: HFlowContainer
var _scroll: ScrollContainer
var _edit: LineEdit
var _declinable := false


func setup(p: PendingAction, _st: GameState) -> bool:
	_p = p
	for o in DecisionOverlays.card_options(p):
		if not o.has("id") or Card.to_int(o["id"], -9999) == -9999:
			continue
		var c := Card.from_dict(o)
		_opts.append({"id": c.id, "name": c.name, "type": main_type(c.types), "card": c})
	# Opzioni scartate (senza id) o meno del minimo: la griglia non potrebbe confermare, quindi
	# finestra generica, che ha sempre un'uscita.
	var raw_count := (p.raw["cardOptions"] as Array).size() if p.raw.get("cardOptions") is Array else 0
	if _opts.is_empty() or _opts.size() < raw_count or _opts.size() < p.min_count:
		return false
	var mandatory: Variant = p.raw.get("mandatory")
	_declinable = (not mandatory) if mandatory is bool else p.min_count == 0
	add_theme_constant_override("separation", 8)
	_build_filters()
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_grid = HFlowContainer.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	_scroll.add_child(_grid)
	var names: Array = []
	for o in _opts:
		var v := host.card_view(o["card"], CARD_SIZE)
		var id: int = o["id"]
		v.clicked.connect(func(_cid: int, button: int) -> void:
			if button == MOUSE_BUTTON_LEFT:
				toggle(id))
		_grid.add_child(v)
		_views[id] = v
		names.append(o["name"])
	host.request_images(names)
	var rows := ceili(_opts.size() / 7.0)
	_scroll.custom_minimum_size.y = minf(rows * (CARD_SIZE.y + 10.0) + 8.0, 2 * (CARD_SIZE.y + 10.0) + 30.0)
	_apply()
	return true


static func main_type(types: Array) -> String:
	for t in TYPE_ORDER:
		if types.has(t):
			return t
	return ""


func _build_filters() -> void:
	var counts := {}
	for o in _opts:
		counts[o["type"]] = counts.get(o["type"], 0) + 1
	if counts.size() < 2 and _opts.size() < 8:
		return # pochi elementi dello stesso tipo: niente filtri
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	var keys: Array = [""]
	if counts.size() > 1:
		for t in TYPE_ORDER:
			if counts.has(t):
				keys.append(t)
		if counts.has(""):
			keys.append(OTHER)
	for k: String in keys:
		var t := "" if k == OTHER else k
		var label := tr("All %d") % _opts.size() if k == "" else "%s %d" % [tr(TYPE_LABELS.get(t, t)), counts[t]]
		var b := DecisionBar._option_button(label, true, true)
		b.set_meta("filter", k)
		b.pressed.connect(func() -> void: set_filter(k))
		row.add_child(b)
		_chips.append(b)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_edit = LineEdit.new()
	_edit.placeholder_text = tr("Search")
	_edit.custom_minimum_size.x = 200
	_edit.clear_button_enabled = true
	_edit.text_changed.connect(func(t: String) -> void: set_search(t))
	row.add_child(_edit)


## Filtro per tipo principale ("Land", "Creature"…, OTHER per le carte senza un tipo noto);
## "" = tutte.
func set_filter(key: String) -> void:
	_filter = key
	_apply()


func set_search(text: String) -> void:
	_search = text.strip_edges().to_lower()
	if _edit != null and _edit.text.strip_edges().to_lower() != _search:
		_edit.text = text
	_apply()


func _matches(o: Dictionary) -> bool:
	var key: String = o["type"] if o["type"] != "" else OTHER
	if _filter != "" and key != _filter:
		return false
	return _search == "" or str(o["name"]).to_lower().contains(_search)


func visible_ids() -> Array:
	var out: Array = []
	for o in _opts:
		if _matches(o):
			out.append(o["id"])
	return out


func selection() -> Array:
	return _sel.duplicate()


func _max() -> int:
	return _p.max_count if _p.max_count > 0 else _opts.size()


func toggle(id: int) -> void:
	if not _views.has(id):
		return
	if _sel.has(id):
		_sel.erase(id)
	elif _sel.size() < _max():
		_sel.append(id)
	elif _max() == 1:
		_sel = [id]
	_apply()
	host.refresh()


func _apply() -> void:
	for o in _opts:
		var v: CardView = _views[o["id"]]
		v.visible = _matches(o)
		v.highlight = "selected" if _sel.has(o["id"]) else ""
	for b in _chips:
		b.set_pressed_no_signal(str(b.get_meta("filter")) == _filter)


func title() -> String:
	var zone := ""
	for o in _opts:
		var z := (o["card"] as Card).zone.to_lower()
		if zone == "":
			zone = z
		elif zone != z:
			zone = "*"
	if ZONE_TITLES.has(zone):
		return tr(ZONE_TITLES[zone])
	return tr("Choose targets") if _p.type == "CHOOSE_TARGETS" else tr("Choose cards")


## Larghezza utile: fino a 7 carte per riga (più la barra di scorrimento), almeno i filtri.
func preferred_width() -> float:
	var n := clampi(_opts.size(), 1, 7)
	return maxf(n * (CARD_SIZE.x + 10.0) - 10.0 + 16.0, 640.0)


func subtitle() -> String:
	return DecisionOverlays.with_source(_p.message, _p)


func info() -> String:
	var mx := _max()
	var mn := _p.min_count
	var rng := (tr("choose %d") % mn) if mn == mx else (tr("%d to %d") % [mn, mx])
	return tr("%d of %d selected · %s") % [_sel.size(), mx, rng]


func buttons() -> Array:
	var out: Array = []
	if _declinable:
		out.append({"label": tr("Choose none"), "action": func() -> void: host.submit(self, GameActions.decline())})
	var n := _sel.size()
	var need := maxi(_p.min_count, 1 if _declinable else 0)
	var ids := _sel.duplicate()
	var act := GameActions.choose_targets(ids) if _p.type == "CHOOSE_TARGETS" \
		else GameActions.ordered_cards(_p.type, ids)
	out.append({"label": tr("CONFIRM"), "primary": true, "disabled": n < need or n > _max(),
		"action": func() -> void: host.submit(self, act)})
	return out
